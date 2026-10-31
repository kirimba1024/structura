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
    func testWholeRoomFollowsApplyUndoRedoAndBoundsWithoutFollowingSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session, source = try XCTUnwrap(parent.editing)
        let original = try Data(contentsOf: fixture.file)
        source.select(.init(.zero, .init(x: 15, y: 3, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor), editing = try XCTUnwrap(child.editing)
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
        var edit = RegionEdit(selection: .init(.init(x: 17, y: 0, z: 2), .init(x: 17, y: 0, z: 2)), state: try BlockCatalog.resolve("stone"))
        edit.expandsStructure = true
        let expansion = AsyncTestCheckpoint(edit)
        editing.perform { document, id in try await document.edit([expansion.value], label: "Expand room", id: id) }
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.requestedBounds, editing.documentBounds)
        XCTAssertEqual(projections.requestedBounds?.upper.x, 17)
        let parentRevision = await source.document.revision, parentHistory = await source.document.history()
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
        let parent = fixture.session, source = try XCTUnwrap(parent.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        source.select(entity)
        await source.waitForSelection()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor), editing = try XCTUnwrap(child.editing)
        let hidden = fixture.root.appendingPathComponent("source-unavailable.nbt")
        try FileManager.default.moveItem(at: fixture.file, to: hidden)
        let before = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        XCTAssertTrue(before.isEntityOnly)
        XCTAssertTrue(before.indices.allSatisfy { $0 == BlockClipboard.omitted })
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        XCTAssertTrue(projections.preservesEntityPose)
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertEqual(projections.composition?.blocks, 0)
        XCTAssertEqual(projections.composition?.entities, 1)
        XCTAssertTrue(projections.sheet?.views.contains { $0.pixelsPerBlock > 1 } == true)
        XCTAssertEqual(projections.sheet?.entities.count,1)
        XCTAssertFalse(projections.icons.isEmpty)
        XCTAssertTrue(projections.sheet?.views.allSatisfy { $0.depths.allSatisfy { $0 < 0 } } == true)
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
        let parent = fixture.session, source = try XCTUnwrap(parent.editing)
        source.select(.init(.init(x: 8, y: 0, z: 0), .init(x: 11, y: 3, z: 3)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor), editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        let request = projections.requestedBounds, revision = await editing.document.revision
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
        let entity = NBT.compound(["id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air, .init(name: "minecraft:stone", properties: [:])],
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

    func testUnavailableEntityIconKeepsTheSavedSelectableMarkerAndExplainsItsFallback() async throws {
        let materials = try await Task.detached { try TestResources.materials() }.value
        let saved = NBT.compound(["id": .string("test:unmodelled"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air],
            indices: [BlockClipboard.omitted], objects: [], entities: [saved], entityScope: .entity)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/unavailable-model")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.materials = materials
        projections.preservesEntityPose = true
        projections.showVirtual(value)
        await projections.waitUntilIdle()
        let warning = "Entity model unavailable: test:unmodelled. Showing an outline of its bounds."
        let iconWarning = "Some entity icons are unavailable. Their markers remain selectable."
        XCTAssertNil(projections.failure, projections.status)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertTrue(projections.sheet?.limitations.contains(iconWarning) == true)
        XCTAssertTrue(projections.status.contains("View warning: " + iconWarning), projections.status)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [saved])).first)
        XCTAssertEqual(projections.sheet?.entities.first?.entity,entity)
        XCTAssertNil(projections.sheet?.entities.first?.icon)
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
        XCTAssertThrowsError(try EntityProjections.render(mesh, origin: .zero, materials: MaterialLibrary(textures: [], layers: [:]),
            pixelLimit: SelectionProjections.roomPixelLimit)) { error in
            XCTAssertTrue(error.localizedDescription.contains("pixel budget"), error.localizedDescription)
        }
    }

}
