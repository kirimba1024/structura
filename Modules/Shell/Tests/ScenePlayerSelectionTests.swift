import Document
import Editing
import Foundation
import Meshing
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ScenePlayerSelectionTests: XCTestCase {
    private func player() -> PlayerData {
        let root = URL(fileURLWithPath: "/in-memory/player-selection")
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(4.5), .double(3), .double(4.5)])])
        return PlayerData(
            id: "selected", name: "Selected Player", file: root.appendingPathComponent("player.dat"), world: root,
            nested: false, root: data, player: data, digest: Data(), dataVersion: 3955)
    }

    func testReadFailureKeepsThePreviousPlayerSelectionAndReportsItsReason() async throws {
        let player = player()
        let entity = try XCTUnwrap(ScenePlayerSession.makeEntity(player))
        let issues = IssueLog(directory: nil)
        let document = WorldDocument(world: player.world) { _ in throw WorldError.invalid("Unreadable selected chunk") }
        let editing = EditingSession(document: document) { _ in }
        let scene = ScenePlayerSession()
        editing.issues = issues
        scene.show(player, entity: entity)
        scene.selectDisplayed(editing: editing)
        scene.pick(BlockRay(origin: SIMD3(0.5, 3.2, 4.5), direction: SIMD3(1, 0, 0), additionalEntities: [entity]), editing: editing, extending: false)
        await scene.waitUntilIdle()
        XCTAssertEqual(scene.selected?.id, player.id)
        XCTAssertTrue(editing.statusModel.message.contains("Unreadable selected chunk"))
        XCTAssertTrue(issues.issues.contains { $0.text.contains("Unreadable selected chunk") })
        await editing.finish()
    }

    func testCancelledReadKeepsThePlayerSelectionWithoutReportingAnError() async throws {
        let player = player()
        let entity = try XCTUnwrap(ScenePlayerSession.makeEntity(player))
        let issues = IssueLog(directory: nil)
        let document = WorldDocument(world: player.world) { _ in throw CancellationError() }
        let editing = EditingSession(document: document) { _ in }
        let scene = ScenePlayerSession()
        editing.issues = issues
        scene.show(player, entity: entity)
        scene.selectDisplayed(editing: editing)
        scene.pick(BlockRay(origin: SIMD3(0.5, 3.2, 4.5), direction: SIMD3(1, 0, 0), additionalEntities: [entity]), editing: editing, extending: false)
        await scene.waitUntilIdle()
        XCTAssertEqual(scene.selected?.id, player.id)
        XCTAssertTrue(issues.issues.isEmpty)
        await editing.finish()
    }
}
