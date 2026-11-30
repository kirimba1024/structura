import Document
import Editing
import Formats
import Foundation
import Meshing
import RenderStyle
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Rendering
@testable import Shell

@MainActor final class ShapedTransformTests: XCTestCase {
    private let source = BlockSelection(.init(x: 3, y: 1, z: 1), .init(x: 7, y: 5, z: 5))

    func testShapedMoveRotateAndMirrorKeepUnselectedDataAfterSaveUndoAndRedoInBothModes() async throws {
        for immediate in [false, true] {
            for operation in 0..<3 {
                let fixture = try EditorFeedbackFixture()
                defer { fixture.remove() }
                try StructureFormat.write(contents(size: fixture.value.size), to: fixture.file)
                let bytes = try Data(contentsOf: fixture.file)
                await fixture.open()
                let editing = try XCTUnwrap(fixture.session.editing)
                editing.setApplyImmediately(immediate)
                editing.select(source)
                let shape: SelectionShape = operation == 1 ? .floor : .ellipsoid
                let thickness = operation == 1 ? 2 : 1
                editing.selectionModel.shape = shape
                editing.selectionModel.thickness = thickness
                await editing.waitForSelection()
                let baseline = try await editing.document.readSelection(source)
                let bounds = try XCTUnwrap(editing.documentBounds)
                let original = try await editing.document.readSelection(bounds)
                let before = await editing.document.snapshot()
                switch operation {
                case 0: editing.blockTransform.move(source.lower + SIMD3(16, 0, 0), in: editing)
                case 1: editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
                default: editing.blockTransform.mirror(around: .x, in: editing)
                }
                editing.blockTransform.finish(in: editing, immediately: immediate)
                await editing.waitForAction()
                await editing.previewWork.wait()
                if !immediate {
                    let pending = await editing.document.snapshot()
                    XCTAssertEqual(pending.stateDigest, before.stateDigest)
                    editing.apply()
                    await editing.waitForAction()
                }
                let current = try await editing.document.readSelection(source)
                var untouched = 0
                for index in 0..<source.volume {
                    let point = BlockPosition(x: index % 5, y: index / 25, z: index / 5 % 5)
                    let world = source.lower + SIMD3(point.x, point.y, point.z)
                    if !shape.contains(world, in: source, thickness: thickness) {
                        untouched += 1
                        XCTAssertEqual(current.state(point), baseline.state(point))
                    }
                }
                XCTAssertEqual(untouched, operation == 1 ? 75 : 44)
                let unselected = try (baseline.entities ?? []).filter { node in
                    let local = try EntityTree.block(node)
                    let point = source.lower + SIMD3(local.x, local.y, local.z)
                    return !shape.contains(point, in: source, thickness: thickness)
                }
                for object in baseline.objects {
                    let point = source.lower + SIMD3(object.position.x, object.position.y, object.position.z)
                    if !shape.contains(point, in: source, thickness: thickness) {
                        XCTAssertEqual(current.objects.first { $0.position == object.position }, object)
                    }
                }
                for node in unselected { XCTAssertEqual(current.entities?.first { $0["Tag"] == node["Tag"] }, node) }
                let accepted = await editing.document.snapshot()
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertNotEqual(accepted.stateDigest, before.stateDigest)
                let full = try await editing.document.readSelection(bounds)
                XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
                try await editing.saveAccepted()
                let saved = try StructureSource(file: fixture.file).clipboard
                assertContents(saved, equalTo: full)
                let savedBytes = try Data(contentsOf: fixture.file)
                editing.undo()
                await editing.waitForAction()
                let undone = try await editing.document.readSelection(bounds)
                assertContents(undone, equalTo: original)
                XCTAssertEqual(try Data(contentsOf: fixture.file), savedBytes)
                editing.redo()
                await editing.waitForAction()
                let redone = try await editing.document.readSelection(bounds)
                assertContents(redone, equalTo: full)
                await fixture.session.shutdown()
            }
        }
    }

    func testBodyMaskKeepsShapeThicknessAndCellsDuringHeldReadsAndContextRefresh() async throws {
        let began = expectation(description: "Shaped move destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let light = [0: SavedLightSection(sky: Data(repeating: 0, count: 2048), block: Data(repeating: 0, count: 2048))]
        let fixture = try PlacementBodyFixture(gate: gate, size: SIMD3(repeating: 5), light: light)
        let editing = fixture.editing
        let bounds = fixture.value.selection(at: .init(x: 8, y: 2, z: 0))
        _ = try await editing.document.edit([RegionEdit(selection: bounds, pasting: fixture.value)], label: "Setup", id: UUID())
        await editing.refreshStatus()
        editing.select(bounds)
        editing.selectionModel.shape = .floor
        editing.selectionModel.thickness = 2
        editing.selectedCells = Set((0..<125).map { bounds.lower + SIMD3($0 % 5, $0 / 25, $0 / 5 % 5) }.filter { ($0.x + $0.z) % 2 == 0 })
        await editing.waitForSelection()
        let request = try XCTUnwrap(editing.selectionRequest)
        let before = await editing.document.snapshot()
        editing.blockTransform.move(.init(x: 80, y: 2, z: 0), in: editing)
        await fulfillment(of: [began], timeout: 5)
        let first = try XCTUnwrap(editing.presentedPreview?.render)
        let body = try XCTUnwrap(fixture.renderer.resolvePreview(first))
        XCTAssertEqual(body.mask.count, 0)
        let masked = try XCTUnwrap(fixture.renderer.resolvePreview(first.placed(at: body.origin, size: fixture.value.size)))
        assertSourceMask(masked, request: request)
        await gate.release()
        await editing.previewWork.wait()
        let exact = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertGreaterThan(exact.mask.count, 0)
        XCTAssertTrue(editing.movePreview(to: .init(x: 81, y: 2, z: 0)))
        let next = try XCTUnwrap(editing.presentedPreview?.render)
        let refreshed = try XCTUnwrap(fixture.renderer.resolvePreview(next))
        XCTAssertEqual(refreshed.mask.count, 0)
        let refreshedMask = try XCTUnwrap(fixture.renderer.resolvePreview(next.placed(at: refreshed.origin, size: fixture.value.size)))
        assertSourceMask(refreshedMask, request: request)
        await editing.previewWork.wait()
        let refreshedExact = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertGreaterThan(refreshedExact.mask.count, 0)
        XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, .init(x: 81, y: 2, z: 0))
        editing.cancel()
        await editing.previewWork.wait()
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        await editing.finish()
        await fixture.renderer.finish()
    }

    private func assertSourceMask(_ body: RenderPreview, request: SelectionRequest, file: StaticString = #filePath, line: UInt = #line) {
        var selected = 0
        for index in 0..<125 {
            let point = request.selection.lower + SIMD3(index % 5, index / 25, index / 5 % 5)
            let expected = request.shape.contains(point, in: request.selection, thickness: request.thickness) && request.cells?.contains(point) != false
            if expected { selected += 1 }
            let quad = TerrainQuad(position: RenderPackPosition(UInt32(point.x & 15), Int32(point.y), UInt32(point.z & 15)), surface: 0, tint: .max, shape: 0)
            XCTAssertEqual(body.replaces(quad, at: point.column), expected, file: file, line: line)
        }
        XCTAssertEqual(selected, 26, file: file, line: line)
    }

    private func contents(size: SIMD3<Int>) -> BlockClipboard {
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for index in 0..<(size.x * size.z) { indices[index] = 1 }
        for index in 0..<125 {
            let p = source.lower + SIMD3(index % 5, index / 25, index / 5 % 5)
            indices[p.x + p.z * size.x + p.y * size.x * size.z] = 1
        }
        let points = [source.lower, BlockPosition(x: 6, y: 2, z: 3), .init(x: 4, y: 5, z: 4)]
        for p in points { indices[p.x + p.z * size.x + p.y * size.x * size.z] = 2 }
        let objects = points.map { point in
            BlockEntity(
                position: point,
                data: .compound([
                    "id": .string("minecraft:barrel"), "Items": .list(type: 10, []), "Typed": .long(9_007_199_254_740_993), "Empty": .list(type: 8, []),
                ])
            ).moved(to: point)
        }
        let entities = points.enumerated().map { index, p in
            NBT.compound([
                "id": .string("minecraft:cow"), "UUID": .ints([0, 1, 0, Int32(index)]), "Tag": .string(String(index)),
                "Pos": .list(type: 6, [.double(Double(p.x) + 0.25), .double(Double(p.y)), .double(Double(p.z) + 0.25)]),
                "Typed": .long(9_007_199_254_740_993), "Empty": .list(type: 8, []),
            ])
        }
        return BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [
                .air, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:barrel", properties: ["facing": "north", "open": "false"]),
            ],
            indices: indices, objects: objects, entities: entities)
    }

    private func byPosition(_ objects: [BlockEntity]) -> [BlockPosition: NBT] {
        Dictionary(uniqueKeysWithValues: objects.map { ($0.position, $0.data) })
    }

    private func assertContents(_ actual: BlockClipboard, equalTo expected: BlockClipboard, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.size, expected.size, file: file, line: line)
        guard actual.size == expected.size else { return }
        for index in expected.indices.indices {
            let point = BlockPosition(
                x: index % expected.size.x, y: index / (expected.size.x * expected.size.z), z: index / expected.size.x % expected.size.z)
            XCTAssertEqual(actual.state(point), expected.state(point), file: file, line: line)
        }
        XCTAssertEqual(byPosition(actual.objects), byPosition(expected.objects), file: file, line: line)
        XCTAssertEqual(byTag(actual.entities), byTag(expected.entities), file: file, line: line)
    }

    private func byTag(_ entities: [NBT]?) -> [String: NBT] {
        Dictionary(uniqueKeysWithValues: (entities ?? []).map { ($0["Tag"]?.text ?? "", $0) })
    }
}
