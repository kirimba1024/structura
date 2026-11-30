import Analysis
import Assets
import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

private actor StairPreviewCapture {
    var geometry: PreviewGeometry?
    func store(_ value: PreviewGeometry?) { geometry = value }
}

@MainActor final class BrushPreviewWorkflowTests: XCTestCase {
    func testRailContextAcrossTheChunkSeamIsVisibleBeforeApply() async throws {
        let origin = BlockPosition(x: 14, y: 0, z: 0)
        let first = origin + SIMD3(1, 0, 0)
        let second = origin + SIMD3(2, 0, 0)
        let rail = try BlockCatalog.resolve("rail")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 2), palette: [.air, rail], indices: [0, 1, 1, 0, 0, 1], objects: [])
        let columns = try ClipboardColumns.build(value, at: origin)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-rail-preview/" + UUID().uuidString)) { address in
            DocumentSource(
                column: columns[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let original = AsyncTestCheckpoint(try await document.readSelection(value.selection(at: origin)))
        let capture = StairPreviewCapture()
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await capture.store(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = try TestResources.java1211Materials()
        let choice = try SurfacePlacement.choice("rail")
        let edit = RegionEdit(
            selection: BlockSelection(origin, origin), state: choice.state, pattern: BlockPattern(choice), cells: [origin])
        editing.replacePreview(.edit(edit, brush: true), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        XCTAssertTrue(editing.presentedPreview?.edit?.summary.contains("2 blocks") == true, editing.previewDetail)
        let captured = await capture.geometry
        let geometry = try XCTUnwrap(captured)
        XCTAssertTrue(Set(geometry.replacedBlocks).isSuperset(of: [origin, first, second]))
        XCTAssertTrue(
            geometry.vertices.indices.contains {
                let point = geometry.position(at: $0) - geometry.origin.vector
                return point.x >= 2 && point.x <= 3 && point.z >= 0 && point.z <= 1
            })
        let clean = await document.status()
        XCTAssertFalse(clean.isDirty)
        editing.apply()
        await editing.waitForAction()
        let after = try await document.column(second.column)
        let linked = try await document.column(first.column)
        XCTAssertEqual(linked?.sections[0]?.state(15, 0, 0).properties["shape"], "east_west")
        XCTAssertEqual(after?.sections[0]?.state(0, 0, 0), rail)
        let accepted = AsyncTestCheckpoint(try await document.readSelection(value.selection(at: origin)))
        let changed = (0..<value.indices.count).filter { index in
            let point = BlockPosition(x: index % 3, y: 0, z: index / 3)
            return original.value.state(point) != accepted.value.state(point)
        }
        XCTAssertEqual(changed.count, 2)
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.column(second.column)
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0), rail)
        await editing.finish()
    }

    func testNativeStairCornerAndSupportAreVisibleBeforeApply() async throws {
        let origin = BlockPosition(x: 14, y: 0, z: 0)
        let stair = origin + BlockDirection.east.vector
        let target = stair + BlockDirection.south.vector
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 2),
            palette: [.air, try BlockCatalog.resolve("oak_stairs[facing=north]"), try BlockCatalog.resolve("oak_fence")], indices: [2, 1, 0, 0], objects: [])
        let columns = try ClipboardColumns.build(value, at: origin)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-stair-preview/" + UUID().uuidString)) { address in
            DocumentSource(
                column: columns[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let capture = StairPreviewCapture()
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await capture.store(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = try TestResources.java1211Materials()
        let choice = try SurfacePlacement.choice("brick_stairs[facing=west]")
        let edit = RegionEdit(
            selection: BlockSelection(target, target), state: choice.state, pattern: BlockPattern(choice), cells: [target])
        editing.replacePreview(.edit(edit, brush: true), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        XCTAssertTrue(editing.presentedPreview?.edit?.summary.contains("3 blocks") == true, editing.previewDetail)
        let captured = await capture.geometry
        let geometry = try XCTUnwrap(captured)
        XCTAssertTrue(Set(geometry.replacedBlocks).isSuperset(of: [origin, stair, target]))
        let arm = geometry.vertices.indices.contains { index in
            let point = geometry.position(at: index) - geometry.origin.vector
            return abs(point.x) < 0.000001 && abs(point.z + 0.4375) < 0.000001 && abs(point.y - 0.375) < 0.000001
        }
        XCTAssertTrue(arm, "The connected east rail must be visible before Apply")
        let before = await document.status()
        XCTAssertFalse(before.isDirty)
        editing.apply()
        await editing.waitForAction()
        let after = try await document.column(stair.column)
        XCTAssertEqual(after?.sections[0]?.state(15, 0, 0).properties["shape"], "inner_left")
        XCTAssertEqual(after?.sections[0]?.state(14, 0, 0).properties["east"], "true")
        editing.undo()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        let restored = try await document.column(stair.column)
        XCTAssertEqual(restored?.sections[0]?.state(15, 0, 0).properties["shape"], "straight")
        await editing.finish()
    }

    func testReplacePreviewCountsPreparedChangesAndMatchesHistoryWithoutRenderMaterials() async throws {
        let bounds = BlockSelection(.zero, .init(x: 7, y: 6, z: 10))
        XCTAssertEqual(bounds.volume, 616)
        for count in [0, 1, 2, 41] {
            let stone = BlockState(name: "minecraft:stone", properties: [:])
            var indices = [UInt16](repeating: 0, count: 4096)
            for i in 0..<count { indices[BlockPosition(x: i % 8, y: i / 8, z: 0).index] = 1 }
            let column = ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in
                DocumentSource(column: column, digest: Data([1]))
            }
            let editing = EditingSession(document: document) { _ in }
            editing.select(bounds)
            editing.materialModel.replaceIdentifier = "minecraft:stone"
            editing.materialModel.replaceMatch = .exactState
            editing.materialModel.replacement.blockIdentifier = "minecraft:glass"
            editing.propose(erase: false, replace: true)
            XCTAssertEqual(editing.previewDetail, "Preparing exact preview…")
            XCTAssertFalse(editing.statusModel.message.contains("616"))
            await editing.previewWork.wait()
            let expected = count == 0 ? "No changes" : "Replace Stone → Glass · Exact state · \(count) block\(count == 1 ? "" : "s")"
            if count == 0 {
                XCTAssertTrue(editing.previewDetail.contains("No blocks would change"), editing.previewDetail)
                XCTAssertNil(editing.previewFailure)
                XCTAssertFalse(editing.canApplyPreview)
            } else {
                XCTAssertEqual(editing.previewDetail, expected)
            }
            XCTAssertEqual(editing.presentedPreview?.edit?.summary, expected)
            let before = await document.history()
            XCTAssertTrue(before.entries.isEmpty)
            editing.apply()
            await editing.waitForAction()
            let history = await document.history()
            XCTAssertEqual(history.entries.count, count == 0 ? 0 : 1)
            if count > 0 { XCTAssertEqual(history.entries.first?.summary, expected) }
            await editing.finish()
        }
    }

    func testBoundsOnlyPreviewKeepsExactCountAndFailedPreparationDisablesApply() async throws {
        let bounds = BlockSelection(.zero, .init(x: 63, y: 32, z: 63))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.select(bounds)
        editing.propose(erase: false)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.previewDetail.contains("\(bounds.volume.formatted()) blocks"), editing.previewDetail)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        XCTAssertNil(editing.previewFailure)
        editing.cancel()
        XCTAssertEqual(editing.previewDetail, "")
        await editing.finish()
        let unknown = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in nil }
        let failed = EditingSession(document: unknown) { _ in }
        failed.select(BlockSelection(.zero, .zero))
        failed.propose(erase: false)
        await failed.previewWork.wait()
        XCTAssertTrue(failed.previewFailure?.contains("unavailable") == true, failed.previewDetail)
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: failed), failed.previewFailure)
        XCTAssertFalse(failed.canApplyPreview)
        await failed.finish()
    }

    func testSparseStrokeHasExactGhostBeyondTheOldBoundingVolumeLimit() async throws {
        let points: Set<BlockPosition> = [.init(x: 1, y: 1, z: 1), .init(x: 61, y: 61, z: 61)]
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let bounds = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 61, y: 61, z: 61))
        XCTAssertGreaterThan(bounds.volume, 131_072)
        var columns = Dictionary(
            uniqueKeysWithValues: bounds.columns.map {
                ($0, ChunkColumn(address: $0, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0))
            })
        for point in points {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            columns[point.column] = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [point.section: SectionPage(y: point.section, palette: [.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
        }
        let edit = RegionEdit(selection: bounds, state: .air, cells: points)
        let geometry = try await PreviewGeometryFixture.build([edit], columns: columns, materials: MaterialLibrary(textures: [], layers: [:]))
        XCTAssertEqual(geometry.changedCells, 2)
        XCTAssertEqual(Set(geometry.replacedBlocks), points)
        XCTAssertEqual(geometry.vertices.count, 72)
        XCTAssertTrue(geometry.vertices.allSatisfy { Int($0.texture.w) & 3 == 1 })
    }

    func testAdjacentPaintCellsAcrossChunkSeamShareNoInternalGhostFace() async throws {
        let points: Set<BlockPosition> = [.init(x: 15, y: 8, z: 8), .init(x: 16, y: 8, z: 8)]
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for point in points {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            columns[point.column] = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
        }
        let edit = RegionEdit(
            selection: BlockSelection(.init(x: 15, y: 8, z: 8), .init(x: 16, y: 8, z: 8)),
            state: BlockState(name: "minecraft:ancient_debris", properties: [:]), cells: points)
        let geometry = try await PreviewGeometryFixture.build([edit], columns: columns, materials: MaterialLibrary(textures: [], layers: [:]))
        XCTAssertEqual(geometry.changedCells, 2)
        XCTAssertEqual(geometry.vertices.count, 60)
        XCTAssertTrue(geometry.vertices.allSatisfy { Int($0.texture.w) & 3 == 0 })
        XCTAssertEqual(Set(geometry.replacedBlocks), points)
    }

    func testSparsePerCellStatesKeepTheirGlobalCoordinatesAcrossPages() async throws {
        let low = BlockPosition(x: 1, y: 1, z: 1)
        let high = BlockPosition(x: 61, y: 61, z: 61)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let bounds = BlockSelection(low, high)
        let columns = Dictionary(
            uniqueKeysWithValues: bounds.columns.map { address in
                let sections = Dictionary(
                    uniqueKeysWithValues: [low, high].filter { $0.column == address }.map {
                        ($0.section, SectionPage(y: $0.section, palette: [.air], indices: [UInt16](repeating: 0, count: 4096)))
                    })
                return (address, ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0))
            })
        var pattern = BlockPattern(.init(state: stone))
        pattern.overrides = [high: .init(state: dirt)]
        let edit = RegionEdit(selection: BlockSelection(low, high), state: stone, pattern: pattern, cells: [low, high])
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024)),
                TexturePixels(name: "dirt", rgba: [UInt8](repeating: 128, count: 1024)),
            ], layers: ["stone": 0, "dirt": 1])
        let geometry = try await PreviewGeometryFixture.build([edit], columns: columns, materials: materials)
        XCTAssertEqual(geometry.changedCells, 2)
        XCTAssertEqual(Set(geometry.vertices.filter { $0.position.y < 2 }.map { Int($0.texture.z) }), [0])
        XCTAssertEqual(Set(geometry.vertices.filter { $0.position.y > 50 }.map { Int($0.texture.z) }), [1])
    }

    func testLargeSolidRegionKeepsItsCaptureLimit() async throws {
        let edit = RegionEdit(selection: BlockSelection(.zero, .init(x: 61, y: 61, z: 61)), state: .air)
        do {
            _ = try await PreviewGeometryFixture.build([edit], columns: [:], materials: MaterialLibrary(textures: [], layers: [:]))
            XCTFail("Accepted an exact preview above the capture limit")
        } catch { XCTAssertTrue(error.localizedDescription.contains("131,072")) }
    }

    func testUnknownStrokeColumnCannotBecomeAirInAnExactPreview() async throws {
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let last = BlockPosition(x: 17, y: 1, z: 1)
        let column = ChunkColumn(address: first.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let edit = RegionEdit(selection: BlockSelection(first, last), state: .air, cells: [first, last])
        do {
            _ = try await PreviewGeometryFixture.build([edit], columns: [first.column: column], materials: MaterialLibrary(textures: [], layers: [:]))
            XCTFail("Unknown required column became air")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unavailable")) }
    }

    func testMissDuringHeldStrokePreservesMotionExactPreviewApplyAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choosePointerTool(.erase)
        editing.beginStroke(fixture.ray(8.5))
        await editing.waitForStroke()
        editing.sampleStroke(BlockRay(origin: SIMD3(8.5, 20, 2.5), direction: SIMD3(0, 1, 0)))
        await editing.waitForStroke()
        XCTAssertTrue(editing.brushModel.strokeActive)
        editing.sampleStroke(fixture.ray(12.5))
        await editing.waitForStroke()
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        XCTAssertNil(editing.overlay)
        XCTAssertEqual(editing.presentedPreview?.proposal.brush, true)
        editing.apply()
        await editing.waitForAction()
        let changed = try await editing.document.column(.init(x: 0, z: 0))
        for x in 8...12 { XCTAssertEqual(changed?.sections[0]?.state(x, 0, 2), .air) }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        for x in 8...12 { XCTAssertEqual(restored?.sections[0]?.state(x, 0, 2).name, "minecraft:stone") }
        await fixture.session.shutdown()
    }

    func testCompassAlignmentKeepsPositionAndFiniteCameraBasisForBothEnds() {
        let position = SIMD3<Double>(12, 100, -24)
        for axis in BlockAxis.allCases {
            for positive in [false, true] {
                var camera = FlightCamera()
                camera.position = position
                camera.align(to: axis, positive: positive, time: 12)
                var expected = SIMD3<Float>.zero
                expected[axis.index] = positive ? -1 : 1
                XCTAssertLessThan(simd_length(camera.forward - expected), 0.000001)
                XCTAssertEqual(camera.position, position)
                XCTAssertEqual(camera.inputAt, 12)
                let frame = CameraSnapshot(position: position, forward: camera.forward, aspect: 1, inputAt: nil)
                XCTAssertEqual(simd_length(frame.right), 1, accuracy: 0.000001)
                XCTAssertEqual(simd_length(frame.up), 1, accuracy: 0.000001)
            }
        }
    }
}
