import TestSupport
import Voxel
import Meshing
import WorldModel
import Assets
@testable import WorldModel
import XCTest
@testable import Shell

@MainActor final class PlayerDisplayTests: XCTestCase {
    func testOversizedPlayerModelReportsTheReasonAndClearsItsSelection() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let original = try TestResources.java1211Materials(),objects = try XCTUnwrap(original.objects)
        let texture = try XCTUnwrap(objects.creatures["player"]?.texture)
        let face: [[Float]] = [[0,0,0,0,0],[16,0,0,1,0],[16,16,0,1,1],[0,16,0,0,1]]
        func materials(faces: Int) -> MaterialLibrary {
            let models = ObjectModels(glyphs: objects.glyphs,atlas: objects.atlas,fingerprint: objects.fingerprint,version: objects.version,
                creatures: ["player":CreatureModel(layer: "TEST_PLAYER",texture: texture)],models: ["TEST_PLAYER":Array(repeating: face,count: faces)],
                blocks: [:],bakedBlocks: [:],properties: [:])
            return MaterialLibrary(textures: original.textures,layers: original.layers,objects: models)
        }
        let data: NBT = .compound(["Pos":.list(type: 6,[.double(2),.double(1),.double(2)])])
        let player = PlayerData(id: "model-limit",name: "Limit Test",file: fixture.root.appendingPathComponent("player.dat"),world: fixture.root,
            nested: false,root: data,player: data,digest: Data(),dataVersion: 3955)
        editing.exportMaterials = materials(faces: 1)
        session.showPlayer(player); await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.displayed?.id,player.id)
        session.scenePlayer.selectDisplayed(editing: editing)
        XCTAssertEqual(session.scenePlayer.selected?.id,player.id)
        let next = PlayerData(id: "second-model",name: "Second Player",file: player.file,world: player.world,nested: false,root: data,player: data,digest: Data(),dataVersion: 3955)
        session.showPlayer(next); await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.selected?.id,next.id)
        editing.exportMaterials = materials(faces: SceneObjects.faceLimit+1)
        session.showPlayer(player); await session.waitForPlayerGeometry()
        XCTAssertNil(session.scenePlayer.displayed); XCTAssertNil(session.scenePlayer.selected)
        XCTAssertNil(session.scenePlayer.entity); XCTAssertNil(session.scenePlayer.selectedShape)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Limit Test") && $0.text.contains("4,096") })
        editing.exportMaterials = materials(faces: 1)
        session.showPlayer(player); await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.displayed?.id,player.id)
        await session.shutdown()
    }

    func testSceneModelAcceptsTheLimitAndRejectsTheNextFace() throws {
        let quad = ObjectQuad(points: [SIMD3(0,0,0),SIMD3(1,0,0),SIMD3(1,1,0),SIMD3(0,1,0)],uv: [.zero,SIMD2(1,0),SIMD2(1,1),SIMD2(0,1)])
        try SceneObjects(origin: .zero,quads: Array(repeating: quad,count: SceneObjects.faceLimit)).validate()
        XCTAssertThrowsError(try SceneObjects(origin: .zero,quads: Array(repeating: quad,count: SceneObjects.faceLimit+1)).validate())
        XCTAssertThrowsError(try SceneObjects(origin: .zero,quads: []).validate())
    }
}
