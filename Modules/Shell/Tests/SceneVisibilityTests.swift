import Document
import Editing
import Formats
import Meshing
import WorldModel
import XCTest
@testable import Shell

@MainActor final class SceneVisibilityTests: XCTestCase {
    func testHiddenEntitiesDoNotInterceptHoverOrClickAndShowingThemRestoresPicking() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),bytes = try Data(contentsOf: fixture.file)
        session.startSelecting()
        let ray = fixture.ray(2.1)
        session.hover(ray); await session.inspection.waitUntilIdle()
        XCTAssertNotNil(session.inspection.entity)
        session.pickTarget(ray,extending: false); await editing.waitForSelection()
        XCTAssertNotNil(editing.selectedEntity)
        session.viewOptions.showsCreatures = false
        XCTAssertNil(session.inspection.entity)
        session.hover(ray); await session.inspection.waitUntilIdle()
        XCTAssertNil(session.inspection.entity)
        XCTAssertEqual(session.inspection.name,"Stone")
        session.pickTarget(ray,extending: false); await editing.waitForSelection()
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection?.lower,.init(x: 2,y: 0,z: 2))
        session.viewOptions.showsCreatures = true
        session.hover(ray); await session.inspection.waitUntilIdle()
        session.pickTarget(ray,extending: false); await editing.waitForSelection()
        XCTAssertNotNil(session.inspection.entity)
        XCTAssertNotNil(editing.selectedEntity)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testEntityIsolationAndDisplayedPlayerRespectTheSameVisibilitySwitch() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        editing.select(cow); session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        let copiedCow = try XCTUnwrap(copy.selectedEntity),copyRay = BlockRay(origin: copiedCow.position+SIMD3(0,5,0),direction: SIMD3(0,-1,0))
        for visible in [true,false,true] {
            child.viewOptions.showsCreatures = visible
            child.hover(copyRay); await child.inspection.waitUntilIdle()
            XCTAssertEqual(child.inspection.entity == copiedCow,visible)
        }
        child.showWorld()
        let data: NBT = .compound(["Pos":.list(type: 6,[.double(12.5),.double(1),.double(4.5)])])
        let player = PlayerData(id: "visibility-player",name: "Visible Player",file: fixture.root.appendingPathComponent("player.dat"),world: fixture.root,
            nested: false,root: data,player: data,digest: Data(),dataVersion: 3955)
        session.showPlayer(player); await session.waitForPlayerGeometry()
        let entity = try XCTUnwrap(session.scenePlayer.entity)
        let ray = BlockRay(origin: SIMD3(12.5,1.5,0.5),direction: SIMD3(0,0,1),additionalEntities: [entity])
        for visible in [true,false,true] {
            session.viewOptions.showsCreatures = visible
            session.hover(ray); await session.inspection.waitUntilIdle()
            session.pickTarget(ray,extending: false); await session.scenePlayer.waitUntilIdle()
            XCTAssertEqual(session.inspection.entity == entity,visible)
            XCTAssertEqual(session.scenePlayer.selected?.id == player.id,visible)
        }
        await session.shutdown()
    }

    func testHidingEntitiesRejectsAPickAlreadyWaitingForItsShape() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false)
        let began = expectation(description: "Pick reached entity geometry"),gate = VisibilityReadGate(began: began)
        var ray = fixture.ray(2.1)
        ray.entityShape = { _ in await gate.wait(); return nil }
        session.pickTarget(ray,extending: false)
        let pending = editing.selectionModel.picking.task
        await fulfillment(of: [began],timeout: 3)
        session.viewOptions.showsCreatures = false
        await gate.release(); await pending?.value
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection?.lower,point)
        await session.shutdown()
    }
}

private actor VisibilityReadGate {
    let began: XCTestExpectation
    private var released = false
    private var continuation: CheckedContinuation<Void,Never>?
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        guard !released else { return }
        began.fulfill()
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}
