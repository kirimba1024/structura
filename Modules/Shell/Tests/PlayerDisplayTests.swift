import AppKit
import Assets
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class PlayerDisplayTests: XCTestCase {
    func testPlayerNameRequiresANearbyUnoccludedHoverEvenWhenSelected() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(12.5), .double(1), .double(4.5)])])
        let player = PlayerData(
            id: "visible-label", name: "Visible Player", file: fixture.root.appendingPathComponent("player.dat"), world: fixture.root,
            nested: false, root: data, player: data, digest: Data(), dataVersion: 3955)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        session.choosePointerTool(.select)
        session.input.active = true
        session.input.prefersLook = false
        let entity = try XCTUnwrap(session.scenePlayer.entity)
        let ray = BlockRay(origin: SIMD3(12.5, 1.5, 0.5), direction: SIMD3(0, 0, 1), additionalEntities: [entity])
        session.camera.position = ray.origin
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        XCTAssertTrue(session.showsScenePlayerLabel)
        session.camera.position = SIMD3(700, 1.5, 0.5)
        XCTAssertFalse(session.showsScenePlayerLabel)
        session.camera.position = ray.origin
        session.scenePlayer.selectDisplayed(editing: editing)
        let wall = BlockPosition(x: 12, y: 1, z: 2)
        _ = try await editing.document.fill(BlockSelection(wall, wall), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        XCTAssertFalse(session.showsScenePlayerLabel)
        XCTAssertNotNil(session.scenePlayer.selected)
        session.clearHover()
        XCTAssertFalse(session.showsScenePlayerLabel)
        await session.shutdown()
    }

    func testOversizedPlayerModelReportsTheReasonAndClearsItsSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(original.objects)
        let texture = try XCTUnwrap(objects.creatures["player"]?.texture)
        let face: [[Float]] = [[0, 0, 0, 0, 0], [16, 0, 0, 1, 0], [16, 16, 0, 1, 1], [0, 16, 0, 0, 1]]
        func materials(faces: Int) -> MaterialLibrary {
            let models = ObjectModels(
                glyphs: objects.glyphs, atlas: objects.atlas, fingerprint: objects.fingerprint, version: objects.version,
                creatures: ["player": CreatureModel(layer: "TEST_PLAYER", texture: texture)], models: ["TEST_PLAYER": Array(repeating: face, count: faces)],
                blocks: [:], bakedBlocks: [:], properties: [:])
            return MaterialLibrary(textures: original.textures, layers: original.layers, objects: models)
        }
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(2), .double(1), .double(2)])])
        let player = PlayerData(
            id: "model-limit", name: "Limit Test", file: fixture.root.appendingPathComponent("player.dat"), world: fixture.root,
            nested: false, root: data, player: data, digest: Data(), dataVersion: 3955)
        editing.exportMaterials = materials(faces: 1)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.displayed?.id, player.id)
        session.scenePlayer.selectDisplayed(editing: editing)
        XCTAssertEqual(session.scenePlayer.selected?.id, player.id)
        let next = PlayerData(
            id: "second-model", name: "Second Player", file: player.file, world: player.world, nested: false, root: data, player: data, digest: Data(),
            dataVersion: 3955)
        session.showPlayer(next)
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.selected?.id, next.id)
        editing.exportMaterials = materials(faces: SceneObjects.faceLimit + 1)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        XCTAssertNil(session.scenePlayer.displayed)
        XCTAssertNil(session.scenePlayer.selected)
        XCTAssertNil(session.scenePlayer.entity)
        XCTAssertNil(session.scenePlayer.selectedShape)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Limit Test") && $0.text.contains("4,096") })
        editing.exportMaterials = materials(faces: 1)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.displayed?.id, player.id)
        await session.shutdown()
    }

    func testDisplayedPlayerDoesNotStealTheSelectionGizmoOrIsolateTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.exportMaterials = try TestResources.java1211Materials()
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(-4), .double(1), .double(-4)])])
        let player = PlayerData(
            id: "display-only", name: "Displayed Player", file: fixture.root.appendingPathComponent("player.dat"), world: fixture.root,
            nested: false, root: data, player: data, digest: Data(), dataVersion: 3955)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        XCTAssertNotNil(session.scenePlayer.entity)
        XCTAssertNil(session.scenePlayer.selectedEntity)
        session.choosePointerTool(.select)
        session.input.active = true
        session.input.prefersLook = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        let camera = CameraSnapshot(position: SIMD3(10, 10, -20), forward: simd_normalize(SIMD3<Float>(-6, -7, 25)), aspect: 1040 / 650, inputAt: nil)
        editing.select(BlockSelection(.zero, .init(x: 4, y: 3, z: 4)))
        await editing.waitForSelection()
        XCTAssertTrue(session.cursorMode)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        XCTAssertNotNil(editing.selection)
        viewport.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.gizmo.bounds, viewport.bounds)
        viewport.updateGizmo(camera: camera)
        let selection = try XCTUnwrap(editing.selection)
        XCTAssertEqual(viewport.gizmo.bodyBox, OutlineBox(selection))
        XCTAssertEqual(viewport.gizmo.projection?.center, selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions))
        XCTAssertNil(viewport.gizmo.projection?.look)
        let creature = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(creature)
        await editing.waitForSelection()
        viewport.updateGizmo(camera: camera)
        XCTAssertEqual(viewport.gizmo.projection?.rings.first?.plane.center, creature.position)
        XCTAssertEqual(session.entityTransform.pose(in: session)?.position, creature.position)
        session.scenePlayer.selectDisplayed(editing: editing)
        viewport.updateGizmo(camera: camera)
        XCTAssertEqual(viewport.gizmo.projection?.rings.first?.plane.center, session.scenePlayer.entity?.position)
        session.scenePlayer.clear()
        editing.clear()
        viewport.updateGizmo(camera: camera)
        XCTAssertNil(viewport.gizmo.projection)
        XCTAssertNil(session.scenePlayer.selectedEntity)
        XCTAssertNotNil(session.scenePlayer.entity)
        XCTAssertFalse(session.canIsolateSelection)
        _ = viewport.cancelTransientInteraction()
        await session.shutdown()
    }

    func testSceneModelAcceptsTheLimitAndRejectsTheNextFace() throws {
        let quad = ObjectQuad(points: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        try SceneObjects(origin: .zero, quads: Array(repeating: quad, count: SceneObjects.faceLimit)).validate()
        XCTAssertThrowsError(try SceneObjects(origin: .zero, quads: Array(repeating: quad, count: SceneObjects.faceLimit + 1)).validate())
        XCTAssertThrowsError(try SceneObjects(origin: .zero, quads: []).validate())
    }
}
