import AppKit
import Assets
import Document
import Editing
import Formats
import Maps
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class InteractionCorrectionsTests: XCTestCase {
    func testDataEditorIdentifiesItsRealBlockEntityGroupAndTemplateAcrossViews() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:chest_minecart")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.setCorner(.init(x: 8, y: 2, z: 7), second: true)
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        let identity = context.identity(in: session)
        XCTAssertEqual(context.target, .block)
        XCTAssertEqual(identity.title, "Blocks in selection")
        XCTAssertEqual(identity.kind, "Block region")
        XCTAssertTrue(context.bulkBlocks)
        XCTAssertNil(context.draft(in: editing))
        XCTAssertTrue(context.source(in: session).contains("source.nbt"))
        session.closeDataEditor()
        session.openDataEditor(entities: true)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.identity(in: session).kind, "Entity group")
        XCTAssertEqual(session.dataEditor?.identity(in: session).title, "Entities in selection")
        session.closeDataEditor()
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities!)).first)
        editing.select(entity)
        XCTAssertNil(SelectionActions(editing: editing, session: session).command(.properties).disabledReason)
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.identity(in: session).title, ObjectNames.label(entity))
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        XCTAssertTrue(try InventoryTargets.read(root, entities: true).contains { $0.key == "Items" })
        session.closeDataEditor()
        session.openTemplateFields()
        session.individual.choose("minecraft:area_effect_cloud", kind: .entity, in: session)
        await session.individual.waitUntilIdle()
        let template = try XCTUnwrap(session.individual.identity(in: session))
        XCTAssertEqual(template.kind, "Effect template")
        session.individual.editorShown = true
        session.individual.editorTab = .nbt
        XCTAssertEqual(session.individual.identity(in: session), template)
        XCTAssertFalse(template.detail.isEmpty)
        await session.shutdown()
    }

    func testInspectingIncompleteBlockDataNeverCreatesAnAirDraft() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, generationStatus: "minecraft:noise")
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) {
            $0 == address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.choose(.init(x: 1, y: 100, z: 1), extending: false)
        await editing.waitForSelection()
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertNil(editing.blockInspection)
        XCTAssertTrue(editing.objectModel.inspectedState.isEmpty)
        XCTAssertFalse(editing.objectModel.inspectedObject)
        XCTAssertTrue(editing.statusModel.message.contains("unavailable"), editing.statusModel.message)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        editing.retire()
    }

    func testIdentityDistinguishesKnownEmptySectionsFromUnavailableColumns() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) {
            $0 == address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.choose(.init(x: 1, y: 100, z: 1), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectionIdentity?.title, "Air")
        editing.choose(.init(x: 17, y: 100, z: 1), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectionIdentity?.title, "Unavailable block")
        XCTAssertNil(editing.selectionModel.selectionState)
        editing.selectionModel.showInformation(
            ChunkColumn(address: .init(x: 1, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), at: .init(x: 17, y: 100, z: 1))
        XCTAssertEqual(editing.selectionIdentity?.title, "Air")
        XCTAssertFalse(editing.selectionModel.informationUnavailable)
        editing.selectionModel.showInformation(
            ChunkColumn(address: .init(x: 1, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, generationStatus: "minecraft:noise"),
            at: .init(x: 17, y: 100, z: 1))
        XCTAssertEqual(editing.selectionIdentity?.title, "Unavailable block")
        editing.retire()
    }

    func testIdentityDistinguishesStructureRegionBlockEntityItemAndEffect() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        XCTAssertEqual(editing.selectionIdentity?.kind, "Structure")
        XCTAssertEqual(editing.selectionIdentity?.title, "source.nbt")
        editing.select(BlockSelection(.zero, .init(x: 3, y: 2, z: 2)))
        XCTAssertEqual(editing.selectionIdentity?.kind, "Structure region")
        editing.choose(.init(x: 10, y: 0, z: 2), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectionIdentity?.title, "Stone")
        XCTAssertEqual(editing.selectionIdentity?.kind, "Block")
        for (id, kind) in [
            ("minecraft:chicken", "Entity"), ("minecraft:pig", "Entity"), ("minecraft:area_effect_cloud", "Effect"), ("minecraft:egg", "Entity"),
        ] {
            let data = try EntityCreation(identifier: id).build(at: SIMD3(1, 1, 1), dataVersion: 3955)
            editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first))
            let identity = try XCTUnwrap(editing.selectionIdentity)
            XCTAssertEqual(identity.kind, kind)
            XCTAssertFalse(identity.title.isEmpty)
            XCTAssertFalse(identity.detail.isEmpty)
        }
        let data = try EntityCreation(kind: .item, identifier: "minecraft:apple", count: 8).build(at: SIMD3(1, 1, 1), dataVersion: 3955)
        editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first))
        XCTAssertEqual(editing.selectionIdentity?.kind, "Dropped item")
        XCTAssertEqual(editing.selectionIdentity?.title, "Apple × 8")
        let custom = try EntityCreation(identifier: "example:chicken").build(at: SIMD3(1, 1, 1), dataVersion: 3955)
        editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, [custom])).first))
        XCTAssertTrue(editing.selectionIdentity?.title.contains("example:chicken") == true)
        await fixture.session.shutdown()
    }

    func testEscapeLeavesTheFieldThenPaintThenSelectionAndTabDoesNotLeaveAForm() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        session.choosePointerTool(.paint)
        func key(_ code: UInt16, _ time: Double) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.escape, 1), editingText: true))
        XCTAssertTrue(session.paintCatalogShown)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.escape, 1.1)))
        XCTAssertFalse(session.paintCatalogShown)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.escape, 1.2)))
        XCTAssertFalse(session.hasSelection)
        XCTAssertNil(session.sheet)
        let before = session.input.prefersLook
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.tab, 1.3), editingText: true))
        XCTAssertEqual(session.input.prefersLook, before)
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.tab, 1.4), editingText: true))
        XCTAssertEqual(session.input.prefersLook, before)
        session.showWorkspace(.data(DataEditorContext(target: .block, title: "Block")))
        session.input.prefersLook = false
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.tab, 1.5), editingText: true))
        XCTAssertFalse(session.showsScene)
        XCTAssertNotNil(session.dataEditor)
        XCTAssertFalse(session.input.prefersLook)
        session.startSelecting()
        session.palettePlacement.start { ticket in
            await Task.yield()
            if session.palettePlacement.accepts(ticket) { session.startSelecting() }
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.tab, 1.6), editingText: true))
        await session.palettePlacement.wait()
        XCTAssertFalse(session.input.prefersLook)
        await session.shutdown()
    }

    func testRayInsideSolidSkipsTheInvisibleConnectedInteriorAndFindsTheVisibleWall() async throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for x in [0, 1, 2, 6] { indices[x] = 1 }
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        var ray = BlockRay(origin: SIMD3(1.25, 0.5, 0.5), direction: SIMD3(1, 0, 0))
        ray.skipsContainingSolid = true
        let hit = try await ray.hit { $0 == column.address ? column : nil }
        XCTAssertEqual(hit?.position, .init(x: 6, y: 0, z: 0))
        XCTAssertEqual(hit?.normal, SIMD3(-1, 0, 0))
        ray = BlockRay(origin: SIMD3(4.5, 0.5, 0.5), direction: SIMD3(1, 0, 0))
        ray.skipsContainingSolid = true
        let outside = try await ray.hit { $0 == column.address ? column : nil }
        XCTAssertEqual(outside?.position, hit?.position)
        let leaves = BlockState(name: "minecraft:oak_leaves", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        let foliage = ChunkColumn(
            address: column.address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [leaves], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        var insideLeaves = BlockRay(origin: SIMD3(1.25, 0.5, 0.5), direction: SIMD3(1, 0, 0))
        insideLeaves.skipsContainingSolid = true
        insideLeaves.isOpaqueVolume = { state in
            let block = RenderBlock(state: state, materials: materials)
            return block.kind == .opaque && block.occlusion.allSatisfy { $0 == .full }
        }
        let leaf = try await insideLeaves.hit { $0 == foliage.address ? foliage : nil }
        XCTAssertEqual(leaf?.position, .init(x: 1, y: 0, z: 0))
    }

    func testPaintAndAllAirVariantsRepairTheVisibleFutureFacesAcrossAChunkBoundary() async throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let point = BlockPosition(x: 15, y: 1, z: 1)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(32, 4, 4), palette: [stone], indices: Array(repeating: 0, count: 512), objects: [])
        let columns = try ClipboardColumns.build(value, at: .zero)
        func faceCells(_ points: [SIMD3<Float>], texture: Float) -> [[Int]] {
            let lower = points.reduce(points[0], min)
            let upper = points.reduce(points[0], max)
            let normal = simd_normalize(simd_cross(points[1] - points[0], points[2] - points[0]))
            let axis = (0..<3).max { abs(normal[$0]) < abs(normal[$1]) }!
            XCTAssertEqual(abs(normal[axis]), 1)
            XCTAssertTrue(points.allSatisfy { point in (0..<3).allSatisfy { point[$0].rounded() == point[$0] } })
            let tangents = (0..<3).filter { $0 != axis }
            var result: [[Int]] = []
            for v in Int(lower[tangents[1]])..<Int(upper[tangents[1]]) {
                for u in Int(lower[tangents[0]])..<Int(upper[tangents[0]]) {
                    var center = lower
                    center[tangents[0]] = Float(u) + 0.5
                    center[tangents[1]] = Float(v) + 0.5
                    result.append([Int(center.x * 2), Int(center.y * 2), Int(center.z * 2), axis * 2 + (normal[axis] > 0 ? 1 : 0), Int(texture)])
                }
            }
            return result
        }
        for state in [
            BlockState(name: "minecraft:black_glazed_terracotta", properties: [:]), .air, BlockState(name: "minecraft:cave_air", properties: [:]),
            BlockState(name: "minecraft:void_air", properties: [:]),
        ] {
            let edit = RegionEdit(selection: BlockSelection(point, point), state: state)
            let geometry = try await PreviewGeometryFixture.build([edit], columns: columns, materials: materials)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) {
                columns[$0].map { DocumentSource(column: $0, digest: Data([1])) }
            }
            let prepared = try await document.prepareEdit([edit], label: "Reference", context: Set(columns.keys))
            let cells = Set(geometry.replacedBlocks)
            var expected: [[Int]: Int] = [:]
            for column in prepared.after.values {
                let neighbors = Dictionary(uniqueKeysWithValues: column.address.neighbors.compactMap { a in prepared.after[a].map { (a, $0) } })
                let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials, merge: false)
                for quad in packet.opaque + packet.translucent {
                    let p = quad.position
                    let owner = BlockPosition(x: column.address.x * 16 + Int(p & 255), y: Int(p >> 8 & 65535) - 2048, z: column.address.z * 16 + Int(p >> 24))
                    guard cells.contains(owner) else { continue }
                    let offset = SIMD3<Float>(
                        Float(column.address.x * 16 - geometry.origin.x), Float(-geometry.origin.y), Float(column.address.z * 16 - geometry.origin.z))
                    let face = try SurfaceMesh.unpack(quad, offset: offset, models: [])
                    for cell in faceCells(Array(face.points), texture: Float(face.texture)) { expected[cell, default: 0] += 1 }
                }
            }
            let destination = try geometry.destinationOnly()
            let vertices = destination.vertices
            let future = RenderBlock(state: state, materials: materials)
            var actual: [[Int]: Int] = [:]
            var hidden = 0
            for index in stride(from: 0, to: vertices.count, by: 6) {
                let face = Array(vertices[index..<index + 6])
                let points = (index..<index + 6).map { SIMD3<Float>(destination.position(at: $0) - geometry.origin.vector) }
                let normal = simd_normalize(simd_cross(points[1] - points[0], points[2] - points[0]))
                for cell in faceCells(points, texture: face[0].texture.z) {
                    let center = SIMD3<Float>(Float(cell[0]) / 2, Float(cell[1]) / 2, Float(cell[2]) / 2)
                    let sample = center + SIMD3<Float>(geometry.origin.vector) + normal * 0.01
                    let outside = BlockPosition(x: Int(floor(sample.x)), y: Int(floor(sample.y)), z: Int(floor(sample.z)))
                    if outside == point, Int(face[0].texture.w) % 4 == 2, future.kind == .opaque, future.occlusion.allSatisfy({ $0 == .full }) {
                        hidden += 6
                        continue
                    }
                    actual[cell, default: 0] += 1
                }
            }
            XCTAssertLessThanOrEqual(hidden, 36, state.name)
            XCTAssertEqual(actual, expected, state.name)
            XCTAssertTrue(cells.contains { $0.column.x == 1 }, state.name)
        }
    }

    func testIsolateKeepsBoundaryFacesAtNearAndFarCameraPositionsAndSupportsMaskOnlyPreview() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 3, 2), palette: [.init(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 12),
            objects: [])
        let origin = BlockPosition(x: -18, y: -3, z: -18)
        let bounds = value.selection(at: origin)
        let columns = try ClipboardColumns.build(value, at: origin)
        let packets = columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        let isolated = try await renderer.prepareIsolation(packets)
        let maskOnly = try await renderer.preparePreview(PreviewGeometry(vertices: [], origin: origin, changedCells: 1, replacedBlocks: [origin]))
        XCTAssertNotNil(maskOnly)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 160, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        for distance in [2.5017, 3.049, 14.003] {
            let eye = center + SIMD3(1.2, 0.8, -1.1) * distance
            let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1, inputAt: nil)
            var images: [[UInt8]] = []
            for isolate in [false, true] {
                var frame = DrawableFrame(texture: texture, camera: camera)
                frame.referenceTerrain = true
                if isolate {
                    frame.isolation = bounds
                    frame.isolatedTerrain = isolated
                }
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task {
                        await renderer.draw(frame) { _, error in
                            XCTAssertNil(error)
                            done.resume()
                        }
                    }
                }
                var pixels = [UInt8](repeating: 0, count: 160 * 160 * 4)
                texture.getBytes(&pixels, bytesPerRow: 160 * 4, from: MTLRegionMake2D(0, 0, 160, 160), mipmapLevel: 0)
                images.append(pixels)
            }
            XCTAssertEqual(images[0], images[1], "Camera distance \(distance)")
            XCTAssertNotEqual(Array(images[1][(80 + 80 * 160) * 4..<(81 + 80 * 160) * 4]), Array(images[1][0..<4]))
        }
        await renderer.finish()
    }

    func testEveryPlaceableVanillaEntityUsesItsModelSpriteOrExplicitlyInvisibleEffect() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let guide = try XCTUnwrap(materials.guide)
        let invisible: Set<String> = ["minecraft:interaction", "minecraft:marker", "minecraft:area_effect_cloud", "minecraft:lightning_bolt"]
        for entry in guide.entries where entry.kinds.contains("entity") && ScenePaletteTab.entities.accepts(entry) {
            let template = try IndividualTemplate.create(kind: .entity, identifier: entry.id, dataVersion: 3955)
            let clipboard = try template.clipboard()
            let column = try XCTUnwrap(ClipboardColumns.build(clipboard, at: .zero).values.first)
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: library, materials: materials).attach(to: empty, column: column)
            XCTAssertFalse(packet.approximateStates.contains("Entity: " + entry.id), entry.id)
            XCTAssertTrue(!packet.objects.isEmpty || invisible.contains(entry.id), entry.id)
        }
    }

    func testIsometricCancelledAndLateNavigationPreservesCameraAndSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.maps.shown = true
        session.maps.chooseMode(.isometric)
        await session.maps.waitUntilIdle()
        let selected = editing.selection
        let camera = session.camera.position
        let navigation = MapIsometricNavigation()
        let ray = BlockRay(origin: SIMD3(10.5, 30, 2.5), direction: SIMD3(0, -1, 0))
        navigation.click(ray, in: session, count: 2)
        navigation.cancel()
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertTrue(session.maps.shown)
        navigation.click(ray, in: session, count: 2)
        session.maps.chooseMode(.surface)
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertTrue(session.maps.shown)
        XCTAssertEqual(editing.selection, selected)
        await session.shutdown()
    }
}
