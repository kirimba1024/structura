import XCTest
import AppKit
@testable import Structura

final class WorkbenchRegressionTests: XCTestCase {
    @MainActor func testTerrainRangeIsFixedAndHasNoDistanceMenu() throws {
        XCTAssertEqual(TerrainRange.chunks,32)
        XCTAssertEqual(TerrainRange.blocks,512)
        XCTAssertThrowsError(try LaunchOptions(["--radius","256"]))
        XCTAssertThrowsError(try LaunchOptions(["--far-radius","1024"]))
        let session = EditorSession(options: try LaunchOptions([]))
        let menus = ApplicationMenu(session: session)
        let view = try XCTUnwrap(menus.root.item(withTitle: "View")?.submenu)
        XCTAssertFalse(view.items.contains { $0.title.contains("distance") })
    }

    func testWindowStartsInsideUsableScreenIncludingNegativeMonitorOrigin() {
        for visible in [NSRect(x: 0,y: 72,width: 1440,height: 780),NSRect(x: -1280,y: 60,width: 1280,height: 620)] {
            let frame = WindowPlacement.initialFrame(preferred: NSSize(width: 1200,height: 828),visibleFrame: visible)
            XCTAssertTrue(visible.contains(frame))
            XCTAssertEqual(frame.midX,visible.midX,accuracy: 0.01)
            XCTAssertEqual(frame.midY,visible.midY,accuracy: 0.01)
        }
    }

    func testMapDirectionUsesTheSameAxesAsItsProjection() {
        var camera = FlightCamera()
        camera.yaw = 0; camera.pitch = 0
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward,projection: .top),SIMD2(0,1))
        camera.yaw = 90
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward,projection: .top).x,-1,accuracy: 0.001)
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward,projection: .north).x,-1,accuracy: 0.001)
        camera.pitch = 45
        XCTAssertGreaterThan(MapInteraction.cameraDirection(camera.forward,projection: .north).y,0)
    }

    func testExactTerrainDoesNotRaiseAFlatGrassSurface() {
        let states = [BlockFill.air,BlockState(name: "minecraft:stone",properties: [:]),BlockState(name: "minecraft:dirt",properties: [:]),BlockState(name: "minecraft:grass_block",properties: [:])]
        let materials = MaterialLibrary(textures: [],layers: ["stone":1,"dirt":2,"grass_block_top":3,"grass_block_side":4])
        let page = SectionPage(y: 0,palette: states,indices: (0..<4096).map { i in
            let y = i/256
            return UInt16(y > 5 ? 0 : y == 5 ? 3 : y == 4 ? 2 : 1)
        })
        let column = ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0)
        let packet = TerrainMesher.build(column,neighbors: [:],materials: materials)
        let top = packet.opaque.filter { $0.surface>>16 & 7 == 3 }
        XCTAssertFalse(top.isEmpty)
        XCTAssertTrue(top.allSatisfy { Int($0.position>>8 & 65535)-2048 == 5 && $0.surface & 65535 == 3 })
        XCTAssertEqual(packet.maximumY,6)
    }

    func testMapFenceColorComesFromBakedModelTexture() {
        let face = ModelFace(shape: 0,texture: 1,direction: 3,cull: nil,coverage: .full,tinted: false)
        let model = BakedModel(faces: [face],boundary: Array(repeating: .full,count: 6),occlusion: Array(repeating: .full,count: 6),missing: false,contained: true)
        let group = ModelGroup(choices: [ModelChoice(model: model,weight: 1)],totalWeight: 1)
        let models = BlockModels(rules: ["minecraft:oak_fence":[ModelRule(condition: .all([]),group: group)]],multipart: [],quads: [],fingerprint: Data())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "missing",rgba: [255,0,255,255]),TexturePixels(name: "oak_planks",rgba: [160,120,70,255])],layers: ["oak_planks":1],models: models)
        XCTAssertEqual(materials.averageColor(for: BlockState(name: "minecraft:oak_fence",properties: [:])),SIMD4(160,120,70,255))
    }

    @MainActor func testNativeMenuHasAllWorkspaceCommandsWithoutAnInnerFileMenu() throws {
        let session = EditorSession(options: try LaunchOptions([])),menus = ApplicationMenu(session: session)
        XCTAssertEqual(menus.root.items.map(\.title),["Structura","File","Edit","World","View","Resources","Window","Help"])
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        XCTAssertTrue(file.items.contains { $0.title == "Open…" && $0.keyEquivalent == "o" })
        XCTAssertTrue(file.items.contains { $0.title == "Save" && $0.keyEquivalent == "s" })
    }
}
