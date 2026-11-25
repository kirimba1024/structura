import Analysis
import Assets
import Document
import Editing
import Inspection
import MapsCore
import Meshing
import Metal
import PixelUI
import RenderStyle
import Rendering
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class EntitySelectionTests: XCTestCase {
    private static let resources = Result { () throws -> MaterialLibrary in
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Minecraft 1.21.1 resources are not installed") }
        return try TestResources.java1211Materials()
    }

    func testThreeRotatedPigsKeepTheSameHoverAndClickTargetAndLateClicksCannotReplaceIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pigs = try [0, 90, 180].enumerated().map { index, yaw in
            try entity(
                "pig", Int32(100 + index), at: SIMD3(4.5, 2, 4.5 + Double(index) * 2), extra: ["Rotation": .list(type: 5, [.float(Float(yaw)), .float(0)])])
        }
        let document = try await document(root, entities: pigs)
        let shapes = EntityShapeCache()
        await shapes.connect(try Self.resources.get())
        let editing = EditingSession(document: document) { _ in }
        let inspection = SceneInspection()
        inspection.connect(document)
        var rays: [BlockRay] = []
        for pig in pigs {
            let prepared = try await shapes.shape(pig)
            let shape = try XCTUnwrap(prepared)
            var ray = BlockRay(origin: SIMD3((shape.lower.x + shape.upper.x) / 2, 8, (shape.lower.z + shape.upper.z) / 2), direction: SIMD3(0, -1, 0))
            ray.entityShape = { try await shapes.shape($0) }
            rays.append(ray)
        }
        for _ in 0..<4 {
            for (pig, ray) in zip(pigs, rays) {
                inspection.update(ray)
                editing.pick(ray, extending: false)
                await editing.waitForSelection()
                await inspection.waitUntilIdle()
                XCTAssertEqual(editing.selectedEntity, pig)
                XCTAssertEqual(inspection.entity, pig)
            }
        }
        editing.pick(rays[0], extending: false)
        editing.pick(rays[2], extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, pigs[2])
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        inspection.clear()
        await editing.finish()
    }

    private func entity(_ id: String, _ uuid: Int32, at point: SIMD3<Double>, extra: [String: NBT] = [:]) throws -> WorldEntity {
        let fields: [String: NBT] = [
            "id": .string("minecraft:" + id), "UUID": .ints([0, 0, 0, uuid]),
            "Pos": .list(type: 6, [.double(point.x), .double(point.y), .double(point.z)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
        ]
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields.merging(extra) { _, new in new })]), dataVersion: 3955).first)
    }

    private func document(_ root: URL, entities: [WorldEntity]) async throws -> WorldDocument {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [BlockState.air, stone], indices: (0..<4096).map { UInt16(($0 & 15) == 8 ? 1 : 0) })
        let column = ChunkColumn(address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, entities: entities)
        let document = WorldDocument(world: root) {
            $0 == column.address ? DocumentSource(column: column, digest: Data()) : nil
        }
        return document
    }

    func testRepeatedSuspendingCowHoverClickAndCancellationKeepTheSameTarget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cow = try entity("cow", 41, at: SIMD3(4.5, 2, 4.5))
        let document = try await document(root, entities: [cow])
        let editing = EditingSession(document: document) { _ in }
        let inspection = SceneInspection()
        let shapes = EntityShapeCache()
        await shapes.connect(try Self.resources.get())
        var ray = BlockRay(origin: SIMD3(0.5, 3, 4.5), direction: SIMD3(1, 0, 0))
        ray.entityShape = { entity in
            try await Task.sleep(for: .microseconds(50))
            return try await shapes.shape(entity)
        }
        inspection.connect(document)
        for i in 0..<64 {
            inspection.update(ray)
            if i % 4 == 0 {
                inspection.clear()
                inspection.update(ray)
            }
            editing.pick(ray, extending: false)
            await editing.waitForSelection()
            await inspection.waitUntilIdle()
            XCTAssertEqual(inspection.entity, cow)
            XCTAssertEqual(editing.selectedEntity, cow)
            inspection.update(ray, entities: false)
            await inspection.waitUntilIdle()
            XCTAssertNil(inspection.entity)
            XCTAssertEqual(inspection.block?.x, 8)
        }
        inspection.clear()
        await inspection.waitUntilIdle()
        await editing.finish()
    }

    func testHoverClickAndBothPreviewsUseOneCowAmongNearbyEntities() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cow = try entity("cow", 1, at: SIMD3(4.5, 2, 4.5))
        let neighbor = try entity("sheep", 2, at: SIMD3(4.75, 2, 4.5))
        let document = try await document(root, entities: [cow, neighbor])
        let editing = EditingSession(document: document) { _ in }
        let ray = BlockRay(origin: SIMD3(0.5, 3, 4.5), direction: SIMD3(1, 0, 0))
        let hover = SceneInspection()
        hover.connect(document)
        hover.update(ray)
        await hover.waitUntilIdle()
        XCTAssertEqual(hover.entity, cow)
        XCTAssertEqual(hover.name, "Cow")
        editing.pick(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, cow)
        XCTAssertEqual(editing.overlay?.outline, hover.outline)
        XCTAssertEqual(editing.selectionSummary, "Selected Cow")
        let request = try XCTUnwrap(editing.selectionRequest)
        let value = try await document.readSelection(request).value
        XCTAssertEqual(value.entities?.count, 1)
        XCTAssertTrue(value.indices.allSatisfy { $0 == BlockClipboard.omitted })
        editing.projections.materials = try Self.resources.get()
        editing.projections.mode = .sides
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.images.count, 6)
        XCTAssertTrue(
            try XCTUnwrap(editing.projections.sheet).views.allSatisfy { view in stride(from: 3, to: view.pixels.count, by: 4).contains { view.pixels[$0] > 0 } }
        )
        let session = DocumentSession(options: try LaunchOptions([]))
        session.camera = FlightCamera(position: ray.origin, yaw: -90, pitch: 0)
        try snapshot(WorkspaceOverlays(session: session, editing: editing), name: "selected-cow", size: CGSize(width: 1200, height: 680))
        editing.projections.mode = .model
        await editing.projections.waitUntilIdle()
        XCTAssertGreaterThan(try XCTUnwrap(editing.projections.model).faces, 10)
        editing.copy()
        await editing.waitForAction()
        XCTAssertEqual(editing.clipboard?.entities?.count, 1)
        editing.choose(BlockPosition(x: 8, y: 3, z: 4), extending: false)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertNil(editing.projections.model, "A different target must not show the previous cow")
        editing.clear()
        await editing.projections.waitUntilIdle()
        XCTAssertNil(editing.selectionRequest)
        XCTAssertTrue(editing.projections.images.isEmpty)
    }

    func testDroppedItemUsesItsVisibleExtentNameCountAndTexturedPreviews() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entity("item", 3, at: SIMD3(4.5, 2, 4.5), extra: ["Item": .compound(["id": .string("minecraft:diamond"), "count": .int(12)])])
        let document = try await document(root, entities: [item])
        let editing = EditingSession(document: document) { _ in }
        let ray = BlockRay(origin: SIMD3(0.5, 2.4, 4.5), direction: SIMD3(1, 0, 0))
        editing.pick(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, item, "The upper half of the visible item must be clickable")
        XCTAssertEqual(ObjectNames.label(item), "Diamond × 12")
        let materials = try Self.resources.get()
        editing.projections.materials = materials
        editing.projections.mode = .sides
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.images.count, 6)
        XCTAssertTrue(try XCTUnwrap(editing.projections.sheet).views.allSatisfy { $0.depths.contains { $0 >= 0 } })
        editing.projections.mode = .model
        await editing.projections.waitUntilIdle()
        let model = try XCTUnwrap(editing.projections.model)
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let frame = ModelFrame(
            texture: texture, eye: ModelOrbit().eye(center: model.center, radius: model.radius, aspect: 1, projectionTangent: CameraSnapshot.tangent),
            center: model.center, aspect: 1)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
        }
        var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
        texture.getBytes(&pixels, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
        let sky = Array(pixels[0..<4])
        XCTAssertGreaterThan(stride(from: 0, to: pixels.count, by: 4).filter { Array(pixels[$0..<$0 + 4]) != sky }.count, 100)
        await renderer.finish()
    }

    func testCoincidentGrassSidesMatchASingleVisibleFaceFromBothDirections() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "grass", rgba: Array(repeating: 255, count: 1024))], layers: ["grass": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        func vertices(_ reverse: Bool) -> [PreviewVertex] {
            (reverse ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3]).map { index in
                PreviewVertex(
                    position: SIMD4(points[index], Float(RenderSurfaceSingleSided)), texture: SIMD4(0.5, 0.5, 0, 0),
                    color: reverse ? SIMD4(1, 0, 0, 1) : SIMD4(0, 1, 0, 1))
            }
        }
        func render(_ vertices: [PreviewVertex], eye: SIMD3<Float>) async throws -> [UInt8] {
            let model = SelectionModel(opaque: vertices, translucent: [], center: SIMD3(0.5, 0.5, 0), radius: 1, faces: vertices.count / 6)
            let ready = try await renderer.prepareModel(model)
            let frame = ModelFrame(texture: texture, eye: eye, center: model.center, aspect: 1)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
            texture.getBytes(&pixels, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
            return pixels
        }
        for z in [Float(2), -2, 0.3, -0.3] {
            let eye = SIMD3<Float>(2, 1.4, z)
            let expected = try await render(vertices(z < 0), eye: eye)
            let paired = try await render(vertices(false) + vertices(true), eye: eye)
            XCTAssertTrue(paired == expected, "The back face must never overwrite its coincident front face")
            let sky = Array(paired[0..<4])
            XCTAssertGreaterThan(stride(from: 0, to: paired.count, by: 4).filter { Array(paired[$0..<$0 + 4]) != sky }.count, 50)
        }
        await renderer.finish()
    }

    func testCursorPreviewTracksCowItemAndBlockWithoutChangingTheSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cow = try entity("cow", 1, at: SIMD3(4.5, 2, 4.5))
        let item = try entity("item", 2, at: SIMD3(4.5, 2, 7.5), extra: ["Item": .compound(["id": .string("minecraft:diamond"), "count": .int(7)])])
        let document = try await document(root, entities: [cow, item])
        let editing = EditingSession(document: document) { _ in }
        editing.select(cow)
        let chosen = editing.selectionRequest
        let materials = try Self.resources.get()
        let inspection = SceneInspection()
        inspection.connect(document, materials: materials)
        for (ray, name) in [
            (BlockRay(origin: SIMD3(0.5, 3, 4.5), direction: SIMD3(1, 0, 0)), "Cow"),
            (BlockRay(origin: SIMD3(0.5, 2.4, 7.5), direction: SIMD3(1, 0, 0)), "Diamond × 7"),
            (BlockRay(origin: SIMD3(10, 3, 4.5), direction: SIMD3(-1, 0, 0)), "Stone"),
        ] {
            inspection.update(ray)
            await inspection.waitUntilIdle()
            XCTAssertEqual(inspection.name, name)
            let image = try XCTUnwrap(inspection.preview.image)
            let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
            XCTAssertGreaterThan(stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count, 100)
            XCTAssertEqual(editing.selectionRequest, chosen)
            inspection.update(ray)
            await inspection.waitUntilIdle()
            XCTAssertTrue(image === inspection.preview.image)
        }
        let session = DocumentSession(options: try LaunchOptions([]))
        session.input.prefersLook = false
        try snapshot(
            CursorInspectionPanel(session: session, inspection: inspection, preview: inspection.preview), name: "under-cursor-stone",
            size: CGSize(width: 320, height: CursorInspectionPanel.height))
        inspection.clear()
        XCTAssertNil(inspection.preview.image)
        XCTAssertNil(inspection.outline)
        XCTAssertTrue(inspection.label.isEmpty)
        XCTAssertEqual(editing.selectionRequest, chosen)
        await editing.finish()
    }

    func testMovingOneSelectedEntityPreservesItsNeighborAndUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cow = try entity("cow", 1, at: SIMD3(4.5, 2, 4.5))
        let neighbor = try entity("sheep", 2, at: SIMD3(4.75, 2, 4.5))
        let document = try await document(root, entities: [cow, neighbor])
        let editing = EditingSession(document: document) { _ in }
        editing.select(cow)
        editing.copy(.move)
        await editing.waitForAction()
        editing.movePreview(to: BlockPosition(x: 6, y: 2, z: 4))
        editing.apply()
        await editing.waitForAction()
        let moved = try await document.column(ColumnAddress(x: 0, z: 0))
        var entities = try XCTUnwrap(moved).entities
        XCTAssertEqual(entities.count, 2)
        XCTAssertTrue(entities.contains(neighbor))
        XCTAssertEqual(entities.first { $0.id == cow.id }?.position, SIMD3(6.5, 2, 4.5))
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(ColumnAddress(x: 0, z: 0))
        entities = try XCTUnwrap(restored).entities
        XCTAssertEqual(entities, [cow, neighbor])
    }

    func testSelectedPassengerPatchKeepsItsVehicleAndOtherPassenger() throws {
        let first = try entity("cow", 1, at: SIMD3(4.5, 2, 4.5))
        let second = try entity("sheep", 2, at: SIMD3(4.75, 2, 4.5))
        let boat = try entity("boat", 4, at: SIMD3(4.5, 2, 4.5), extra: ["Passengers": .list(type: 10, [first.data, second.data])])
        let patch = EntityPatch(before: [first.data], after: [], scoped: false, selected: true)
        let result = try patch.applying(to: [boat.data])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0]["Passengers"]?.items, [second.data])
        XCTAssertThrowsError(try patch.applying(to: result))
    }

    func testRemovingSelectedEntityFromTheInspectorKeepsTheNeighbor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cow = try entity("cow", 1, at: SIMD3(4.5, 2, 4.5))
        let neighbor = try entity("sheep", 2, at: SIMD3(4.75, 2, 4.5))
        let document = try await document(root, entities: [cow, neighbor])
        let editing = EditingSession(document: document) { _ in }
        editing.select(cow)
        editing.inspectEntities()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.entityInspection?.request.entity, cow)
        editing.proposeEntities(remove: true)
        await editing.settleCurrentAction()
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.entityPatch?.before, [cow.data])
        editing.apply()
        await editing.waitForAction()
        let column = try await document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(column?.entities, [neighbor])
        XCTAssertNil(editing.selectedEntity)
        XCTAssertNil(editing.selection)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(restored?.entities, [cow, neighbor])
    }

    func testEntityExtendingAcrossAChunkEdgeIsPickedBeforeUnknownTerrain() async throws {
        let cow = try entity("cow", 1, at: SIMD3(16.1, 2, 4.5))
        let empty = ChunkColumn(address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let adjacent = ChunkColumn(address: ColumnAddress(x: 1, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [cow])
        let ray = BlockRay(origin: SIMD3(15.9, 3, 0.5), direction: SIMD3(0, 0, 1))
        let target = try await ray.target { address in address == empty.address ? empty : address == adjacent.address ? adjacent : nil }
        guard case .entity(let picked) = target else { return XCTFail("An entity crossing the neighboring chunk must remain clickable") }
        XCTAssertEqual(picked, cow)
    }

    private func snapshot<V: View>(_ view: V, name: String, size: CGSize) throws {
        let host = NSHostingView(
            rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink)
                .preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
        XCTAssertEqual(host.fittingSize, size)
    }
}
