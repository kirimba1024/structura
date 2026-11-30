import Analysis
import Assets
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateProjectionTests: XCTestCase {
    func testLayerChangesKeepCoordinatesAndZoomInAllSixViews() throws {
        let size = SIMD3(8, 8, 8)
        let point = BlockPosition(x: 3, y: 1, z: 4)
        var indices = [UInt32](repeating: 0, count: 512)
        indices[point.x + point.z * size.x + point.y * size.x * size.z] = 1
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices, objects: [])
        let plain = try SelectionProjections.render(value, origin: .zero, materials: nil, coloring: .blocks, layers: [], scope: .structure)
        let sizeOnScreen = SIMD2<Double>(86, 110)
        for layer in [ProjectionLayers.envelope, .cavern, .aura, .ground, [.envelope, .aura, .cavern, .ground]] {
            let changed = try SelectionProjections.render(value, origin: .zero, materials: nil, coloring: .blocks, layers: layer, scope: .structure)
            for (before, after) in zip(plain.views, changed.views) {
                XCTAssertEqual(before.contentGeometry, after.contentGeometry)
                var viewport = ProjectionViewport()
                let original = try XCTUnwrap(viewport.point(point, view: before, in: sizeOnScreen))
                let withLayer = try XCTUnwrap(viewport.point(point, view: after, in: sizeOnScreen))
                XCTAssertEqual(original.x, withLayer.x, accuracy: 0.000001)
                XCTAssertEqual(original.y, withLayer.y, accuracy: 0.000001)
                viewport.magnify(by: 3, image: viewport.frameSize(for: before), in: sizeOnScreen, at: SIMD2(31, 52))
                let initial = try XCTUnwrap(viewport.point(point, view: before, in: sizeOnScreen))
                let layered = try XCTUnwrap(viewport.point(point, view: after, in: sizeOnScreen))
                XCTAssertEqual(initial.x, layered.x, accuracy: 0.000001)
                XCTAssertEqual(initial.y, layered.y, accuracy: 0.000001)
                viewport.fit(after)
                let fitted = viewport.imageRect(for: after, in: sizeOnScreen)
                XCTAssertLessThanOrEqual(fitted.size.x, sizeOnScreen.x)
                XCTAssertLessThanOrEqual(fitted.size.y, sizeOnScreen.y)
            }
        }
    }

    func testProtectedCopyUsesTheShownMasksOnlyForTheirExactCapture() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let size = SIMD3(9, 8, 9)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0...4 {
            for z in 2...6 {
                for x in 2...6 where y == 0 || y == 4 || x == 2 || x == 6 || z == 2 || z == 6 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        let protrusion = BlockPosition(x: 7, y: 2, z: 1)
        indices[protrusion.x + protrusion.z * size.x + protrusion.y * size.x * size.z] = 1
        let stone = try BlockCatalog.resolve("stone")
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, stone], indices: indices, objects: [])
        try await parent.workshop.create(value, to: fixture.root.appendingPathComponent("Protected.nbt"))
        let editing = try XCTUnwrap(parent.workshop.activeEditor?.editing)
        editing.selectDocument()
        let full = try XCTUnwrap(editing.selectionRequest)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.layers = [.envelope]
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNotNil(projections.volumeOverlay)
        let projected = try XCTUnwrap(projections.projectedSpace(for: full))

        func checkCopy(_ request: SelectionRequest) async throws -> BlockClipboard {
            let captured = try await editing.document.readSelection(request)
            let cold = try PlacementSpace.envelope.prepare(captured.value)
            editing.prepareProtectedSpace(.envelope)
            await editing.waitForAction()
            let copy = try XCTUnwrap(editing.clipboard)
            XCTAssertTrue(copy.hasSameBlocks(as: cold.value))
            XCTAssertEqual(copy.objects, cold.value.objects)
            XCTAssertEqual(copy.entities, cold.value.entities)
            XCTAssertEqual(editing.clipboardOrigin, request.selection.lower + cold.offset)
            return copy
        }

        let captured = try await editing.document.readSelection(full)
        XCTAssertNotNil(projected.matching(captured.value, revision: captured.revision))
        let wholeCopy = try await checkCopy(full)
        XCTAssertTrue(wholeCopy.indices.contains(BlockClipboard.omitted))
        XCTAssertTrue(wholeCopy.palette.indices.contains { wholeCopy.palette[$0].isAir && wholeCopy.indices.contains(UInt32($0)) })

        editing.select(BlockSelection(.init(x: 2, y: 0, z: 2), .init(x: 6, y: 4, z: 6)))
        let smaller = try XCTUnwrap(editing.selectionRequest)
        XCTAssertNil(projections.projectedSpace(for: smaller))
        let smallerCopy = try await checkCopy(smaller)
        XCTAssertLessThan(smallerCopy.size.x, wholeCopy.size.x)

        projections.layers = []
        projections.shown = false
        editing.perform { document, id in try await document.fill(BlockSelection(protrusion, protrusion), with: .air, id: id) }
        await editing.waitForAction()
        editing.selectDocument()
        let changed = try await editing.document.readSelection(full)
        XCTAssertNotEqual(changed.revision, captured.revision)
        XCTAssertNil(projections.projectedSpace(for: full))
        XCTAssertNil(projected.matching(changed.value, revision: changed.revision))
        let editedCopy = try await checkCopy(full)
        XCTAssertFalse(editedCopy.hasSameBlocks(as: wholeCopy))
        await parent.shutdown()
    }

    func testWholeRoomFollowsApplyUndoRedoAndBoundsWithoutFollowingSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        let original = try Data(contentsOf: fixture.file)
        source.select(.init(.zero, .init(x: 15, y: 3, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertEqual(projections.requestedBounds, editing.documentBounds)
        let bounds = try XCTUnwrap(projections.requestedBounds)
        let before = try XCTUnwrap(projections.sheet).views.map(\.pixels)
        let revision = await source.document.revision
        let history = await source.document.history()
        editing.select(.init(.init(x: 10, y: 0, z: 2), .init(x: 10, y: 0, z: 2)))
        await editing.waitForSelection()
        XCTAssertEqual(projections.requestedBounds, bounds)
        XCTAssertEqual(projections.sheet?.views.map(\.pixels), before)
        let point = BlockPosition(x: 10, y: 0, z: 2)
        editing.submit(.edit(RegionEdit(selection: .init(point, point), state: try BlockCatalog.resolve("gold_block")), label: "Paint"), immediately: false)
        await editing.previewWork.wait()
        XCTAssertEqual(projections.sheet?.views.map(\.pixels), before)
        editing.apply()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        let applied = try XCTUnwrap(projections.sheet).views.map(\.pixels)
        XCTAssertNotEqual(applied, before)
        XCTAssertEqual(projections.requestedBounds, bounds)
        editing.undo()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.sheet?.views.map(\.pixels), before)
        editing.redo()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.sheet?.views.map(\.pixels), applied)
        let edit = try RegionEdit(selection: .init(.init(x: 17, y: 0, z: 2), .init(x: 17, y: 0, z: 2)), state: BlockCatalog.resolve("stone"))
            .expandingStructure()
        let expansion = AsyncTestCheckpoint(edit)
        editing.perform { document, id in try await document.edit([expansion.value], label: "Expand room", id: id) }
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.requestedBounds, editing.documentBounds)
        XCTAssertEqual(projections.requestedBounds?.upper.x, 17)
        let parentRevision = await source.document.revision
        let parentHistory = await source.document.history()
        XCTAssertEqual(parentRevision, revision)
        XCTAssertEqual(parentHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(child.maps.shown)
        await parent.shutdown()
    }

    func testSavedEntityPoseAndWholeRoomRemainAvailableWithoutTheSourceFile() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:pig")
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        source.select(entity)
        await source.waitForSelection()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let hidden = fixture.root.appendingPathComponent("source-unavailable.nbt")
        try FileManager.default.moveItem(at: fixture.file, to: hidden)
        let before = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        XCTAssertFalse(before.isEntityOnly)
        XCTAssertTrue(before.indices.allSatisfy { before.palette[Int($0)].isAir })
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        XCTAssertTrue(projections.preservesEntityPose)
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertEqual(projections.composition?.blocks, 0)
        XCTAssertEqual(projections.composition?.entities, 1)
        XCTAssertTrue(projections.sheet?.views.contains { $0.pixelsPerBlock > 1 } == true)
        XCTAssertGreaterThan(Set(projections.sheet?.views.map { Data($0.pixels) } ?? []).count, 1)
        let after = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        XCTAssertEqual(after.entities, before.entities)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
        try FileManager.default.moveItem(at: hidden, to: fixture.file)
        await parent.shutdown()
    }

    func testIndependentLayersAreBoundedAndRetirementCannotRecreateRoomWork() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(.init(.init(x: 8, y: 0, z: 0), .init(x: 11, y: 3, z: 3)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        let request = projections.requestedBounds
        let revision = await editing.document.revision
        for raw in 0..<16 {
            projections.layers = ProjectionLayers(rawValue: raw)
            await projections.waitUntilIdle()
            XCTAssertNil(projections.failure, projections.status)
            XCTAssertEqual(projections.layers.rawValue, raw)
            XCTAssertEqual(projections.requestedBounds, request)
            XCTAssertEqual(projections.sheet?.views.map(\.geometry.projection), SelectionProjections.order)
            XCTAssertEqual(projections.sheet?.groundY != nil, raw & ProjectionLayers.ground.rawValue != 0)
            XCTAssertLessThanOrEqual(projections.cachedSheetCount, 4)
            XCTAssertLessThanOrEqual(projections.cachedSheetBytes, 32 << 20)
        }
        for raw in (0..<16).reversed() { projections.layers = ProjectionLayers(rawValue: raw) }
        editing.retire()
        await projections.waitUntilIdle()
        XCTAssertNil(projections.requestedBounds)
        XCTAssertNil(projections.sheet)
        XCTAssertTrue(projections.images.isEmpty)
        XCTAssertFalse(projections.running)
        XCTAssertNil(editing.roomProjectionSession())
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, revision)
        await parent.shutdown()
    }

    func testMixedRoomWithUnavailableCellsKeepsAnExplicitFailure() async throws {
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: [1, BlockClipboard.omitted], objects: [], entities: [entity])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/mixed-room")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.showVirtual(value)
        await projections.waitUntilIdle()
        XCTAssertFalse(value.isEntityOnly)
        XCTAssertEqual(projections.composition?.blocks, 1)
        XCTAssertEqual(projections.composition?.excluded, 1)
        XCTAssertTrue(projections.failure?.contains("blocks are unavailable") == true, projections.status)
        XCTAssertTrue(projections.images.isEmpty)
    }

    func testUnavailableEntityModelKeepsTheSavedDataAndExplainsItsOutline() async throws {
        let materials = try await Task.detached { try TestResources.materials() }.value
        let saved = NBT.compound([
            "id": .string("test:unmodelled"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air],
            indices: [BlockClipboard.omitted], objects: [], entities: [saved], entityScope: .entity)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/unavailable-model")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.materials = materials
        projections.preservesEntityPose = true
        projections.showVirtual(value)
        await projections.waitUntilIdle()
        let warning = "Entity model unavailable: test:unmodelled. Showing an outline of its bounds."
        XCTAssertNil(projections.failure, projections.status)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertTrue(projections.sheet?.limitations.contains(warning) == true)
        XCTAssertTrue(projections.status.contains(warning), projections.status)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [saved])).first)
        XCTAssertEqual(value.entities, [saved])
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        XCTAssertTrue(mesh.limitations.contains(warning))
    }

    func testWholeRoomImageBudgetRefusesBeforeAllocatingSixLargeCanvases() throws {
        let size = SIMD3(1536, 1, 768)
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [.air], indices: [UInt32](repeating: 0, count: size.x * size.z), objects: [])
        XCTAssertThrowsError(try SelectionProjections.render(value, origin: .zero, materials: nil, coloring: .blocks, layers: [], scope: .structure)) {
            XCTAssertTrue($0.localizedDescription.contains("pixel budget"), $0.localizedDescription)
        }
    }
    func testEntityImageBudgetRefusesBeforeRasterAllocation() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1000, 0, 0), SIMD3(1000, 1000, 1000), SIMD3(0, 1000, 1000)]
        let face = SurfaceFace(points: points, uv: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], texture: 0, color: SIMD4(repeating: 1))
        let mesh = SurfaceMesh(faces: [face], limitations: [])
        XCTAssertThrowsError(
            try EntityProjections.render(
                mesh, origin: .zero, materials: MaterialLibrary(textures: [], layers: [:]),
                pixelLimit: SelectionProjections.roomPixelLimit)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("pixel budget"), error.localizedDescription)
        }
    }

}
