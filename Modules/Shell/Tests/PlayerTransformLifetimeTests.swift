import AppKit
import Assets
import Concurrency
import DataEditing
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class PlayerTransformLifetimeTests: XCTestCase {
    func testCanonicallyEqualNewPlayerInputRejectsQueuedSuccessAndFailure() async throws {
        for valid in [true, false] {
            try await verifyPlayerSourceChangesWhileApplying(valid: valid)
        }
    }

    private func verifyPlayerSourceChangesWhileApplying(valid: Bool) async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let loading = Task { await session.players.loadIfNeeded() }
        await fixture.gate.waitUntilStarted()
        await fixture.gate.release()
        await loading.value
        let chosen = await session.players.choose(fixture.scenario.player.id)
        XCTAssertTrue(chosen)
        guard case .compound(var fields) = fixture.scenario.player.player else {
            XCTFail("The player fixture must have a compound root")
            return
        }
        fields["CustomString"] = .string("\u{e9}")
        let source = valid ? try SNBT.encode(.compound(fields)) : "{CustomString:\"\u{e9}\""
        let changed = source.replacingOccurrences(of: "\u{e9}", with: "e\u{301}")
        XCTAssertEqual(source, changed)
        XCTAssertNotEqual(Array(source.utf8), Array(changed.utf8))
        session.players.text = source
        let issues = IssueLog(directory: nil, mode: .off)
        editing.issues = issues
        try await applyPlayerAfterInputChanges(in: fixture, changed: changed)
        XCTAssertEqual(Array(session.players.text.utf8), Array(changed.utf8))
        XCTAssertTrue(session.entityTransform.hasPlayerPreview)
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertTrue(issues.issues.isEmpty)
        let writes = await fixture.gate.writes
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    private func applyPlayerAfterInputChanges(in fixture: PlayerTransformFixture, changed: String) async throws {
        let session = fixture.session
        let worker = session.players.worker
        let began = expectation(description: "Player worker occupied")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = Task {
            try await worker.run {
                began.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [began], timeout: 5)
        let queued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in worker.outstanding >= 2 }, object: nil)
        let applying = Task { await session.entityTransform.applyPlayer(in: session) }
        await fulfillment(of: [queued], timeout: 5)
        session.players.text = changed
        gate.signal()
        _ = try await holding.value
        await applying.value
    }

    func testInvalidPlayerTransformInputKeepsTheDraftAndReportsItsCauseWithoutSaving() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let loading = Task { await session.players.loadIfNeeded() }
        await fixture.gate.waitUntilStarted()
        await fixture.gate.release()
        await loading.value
        let chosen = await session.players.choose(fixture.scenario.player.id)
        XCTAssertTrue(chosen)
        session.players.text = "[]"
        let issues = IssueLog(directory: nil, mode: .off)
        editing.issues = issues
        await session.entityTransform.applyPlayer(in: session)
        XCTAssertEqual(session.players.text, "[]")
        XCTAssertTrue(session.entityTransform.hasPlayerPreview)
        let expected = "Unable to move player: SNBT must contain one root compound"
        XCTAssertEqual(editing.statusModel.actionError, expected)
        XCTAssertEqual(issues.issues.map(\.text), [expected])
        let writes = await fixture.gate.writes
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    func testSelectingTheDisplayedPlayerAfterACreatureImmediatelyRebindsEveryPoseControl() async throws {
        for fromMap in [false, true] {
            let fixture = try PlayerTransformFixture()
            defer { fixture.remove() }
            try await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            _ = session.cancelGhost()
            await session.waitForPlayerGeometry()
            let player = try XCTUnwrap(session.scenePlayer.entity)
            session.scenePlayer.clear()
            let cowData: NBT = .compound(["id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(1), .double(70), .double(1)])])
            let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, [cowData])).first)
            editing.select(cow)
            session.entityTransform.activate(in: session)
            if fromMap {
                session.selectMapEntity(MapEntity(name: "Player", position: try EntityTree.block(player.data), entity: player))
            } else {
                session.scenePlayer.selectDisplayed(editing: editing)
            }
            var pose = try XCTUnwrap(session.entityTransform.pose(in: session), "The player has visible controls without another click")
            pose.position.x += 2.25
            pose.yaw = 73
            pose.pitch = -24
            session.entityTransform.update(pose, in: session)
            await session.entityTransform.waitUntilIdle()
            XCTAssertTrue(session.entityTransform.hasPlayerPreview)
            XCTAssertEqual(session.scenePlayer.entity?.position, pose.position)
            XCTAssertEqual(session.scenePlayer.entity?.yaw, Float(pose.yaw))
            XCTAssertEqual(session.scenePlayer.entity.map(EntityPose.init)?.pitch, pose.pitch)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
            await session.shutdown()
        }
    }

    func testPendingPlayerMoveKeepsItsSceneSelectionUntilApplyOrCancel() async throws {
        for apply in [false, true] {
            let fixture = try PlayerTransformFixture()
            defer { fixture.remove() }
            try await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let pose = try XCTUnwrap(fixture.pose)
            let cowData: NBT = .compound([
                "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(4.5), .double(16), .double(4.5)]),
            ])
            let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, [cowData])).first)
            let ray = BlockRay(origin: cow.position + SIMD3(0, 5, 0), direction: SIMD3(0, -1, 0), additionalEntities: [cow])
            session.startSelecting()
            editing.setApplyImmediately(false)

            session.pickTarget(ray, extending: false)
            await session.scenePlayer.waitUntilIdle()
            XCTAssertEqual(editing.statusModel.message, "Apply or cancel the current preview first")
            XCTAssertEqual(session.scenePlayer.selected?.id, fixture.scenario.player.id)
            XCTAssertEqual(session.entityTransform.pose(in: session), pose)
            XCTAssertNil(editing.selectedEntity)
            XCTAssertTrue(EditorCommand.apply.enabled(in: session))

            if apply {
                let loading = Task { await session.players.loadIfNeeded() }
                await fixture.gate.waitUntilStarted()
                await fixture.gate.release()
                await loading.value
                await session.entityTransform.applyPlayer(in: session)
                XCTAssertEqual(try EntityTree.position(SNBT.decode(session.players.text)), pose.position)
            } else {
                EditorCommand.cancel.perform(in: session)
                await session.waitForPlayerGeometry()
                XCTAssertEqual(session.scenePlayer.entity?.position, fixture.scenario.player.position)
            }
            XCTAssertFalse(session.entityTransform.hasPlayerPreview)
            XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
            session.pickTarget(ray, extending: false)
            await session.scenePlayer.waitUntilIdle()
            XCTAssertEqual(editing.selectedEntity, cow)
            XCTAssertNil(session.scenePlayer.selected)
            await session.shutdown()
        }
    }

    func testRapidPlayerMovesFinishAtTheLatestPoseAndCancelRestoresTheSavedProfile() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        for index in 1...30 {
            pose.position.x = Double(index) + 0.125
            session.entityTransform.update(pose, in: session)
            if index.isMultiple(of: 3) { await Task.yield() }
        }
        await session.entityTransform.waitUntilIdle()
        XCTAssertEqual(session.scenePlayer.entity?.position, pose.position)
        XCTAssertTrue(session.entityTransform.hasPlayerPreview)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertTrue(session.cancelGhost())
        await session.waitForPlayerGeometry()
        try verifyCancelledPlayerMove(fixture)
        await session.shutdown()
    }

    private func verifyCancelledPlayerMove(_ fixture: PlayerTransformFixture) throws {
        let position = fixture.session.scenePlayer.entity?.position
        let preview = fixture.session.entityTransform.hasPlayerPreview
        let bytes = try Data(contentsOf: fixture.scenario.file)
        XCTAssertEqual(position, fixture.scenario.player.position)
        XCTAssertFalse(preview)
        XCTAssertEqual(bytes, fixture.scenario.original)
    }

    func testCancelDuringReloadCannotApplyTheOldPlayerPose() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let applying = Task { await session.entityTransform.applyPlayer(in: session) }
        await fixture.gate.waitUntilStarted()
        XCTAssertTrue(session.cancelGhost())
        await fixture.gate.release()
        await applying.value
        await session.waitForPlayerGeometry()
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player), fixture.scenario.player.player)
        XCTAssertEqual(session.scenePlayer.entity?.position, fixture.scenario.player.position)
        XCTAssertFalse(session.entityTransform.hasPlayerPreview)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    func testReopeningTheSameWorldRejectsTheOldApplyAndKeepsTheNewDraft() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let applying = Task { await session.entityTransform.applyPlayer(in: session) }
        await fixture.gate.waitUntilStarted()
        try await fixture.reopen()
        session.players.text = try SNBT.encode(fixture.scenario.updated)
        let editing = try XCTUnwrap(session.editing)
        let message = editing.statusModel.message
        await fixture.gate.release()
        await applying.value
        await session.waitForPlayerGeometry()
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player), fixture.scenario.updated)
        XCTAssertEqual(editing.statusModel.message, message)
        XCTAssertNil(session.scenePlayer.displayed)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    func testFocusLossKeepsThePlayerPreviewWithoutApplyingUntilExplicitApply() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.brushModel.applyImmediately = true
        session.entityTransform.finishGesture(in: session)
        await fixture.gate.waitUntilStarted()
        session.releaseInput()
        await fixture.gate.release()
        for _ in 0..<400 where session.players.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(session.players.busy)
        XCTAssertTrue(session.entityTransform.hasPlayerPreview)
        await session.players.reload()
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player), fixture.scenario.player.player)
        await session.entityTransform.applyPlayer(in: session)
        let applied = try SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player)
        XCTAssertEqual(try EntityTree.position(applied), try XCTUnwrap(fixture.pose).position)
        XCTAssertEqual(applied["Inventory"], fixture.scenario.player.player["Inventory"])
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    func testSavePlayerCannotWriteANewDraftAfterReopeningDuringReload() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let saving = Task { await session.entityTransform.savePlayer(in: session) }
        await fixture.gate.waitUntilStarted()
        try await fixture.reopen()
        session.players.text = try SNBT.encode(fixture.scenario.updated)
        await fixture.gate.release()
        await saving.value
        let writes = await fixture.gate.writes
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player), fixture.scenario.updated)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }

    func testPanelApplySurvivesRepeatedInactiveViewportUpdates() async throws {
        let fixture = try PlayerTransformFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let session = fixture.session
        let viewport = MetalViewport(session: fixture.session)
        session.releaseInput()
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x = 21.625
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        let applying = Task { await session.entityTransform.applyPlayer(in: session) }
        await fixture.gate.waitUntilStarted()
        for _ in 0..<20 { viewport.updateInput() }
        await fixture.gate.release()
        await applying.value
        XCTAssertFalse(session.entityTransform.hasPlayerPreview)
        XCTAssertEqual(try EntityTree.position(SNBT.decode(session.players.text).preservingEmptyListTypes(from: fixture.scenario.player.player)), pose.position)
        XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), fixture.scenario.original)
        await session.shutdown()
    }
}

@MainActor private final class PlayerTransformFixture {
    let scenario: PlayerSaveScenario
    let session: DocumentSession
    let gate: PlayerTransformGate
    private let materials: MaterialLibrary
    private(set) var pose: EntityPose?

    init() throws {
        materials = try TestResources.java1211Materials()
        scenario = try PlayerSaveScenario(nested: false, rich: true)
        gate = PlayerTransformGate(player: scenario.player)
        let gate = gate
        let players = PlayerSession(
            load: { _ in await gate.read() },
            write: { player, text in
                await gate.recordWrite()
                return try player.replacing(SNBT.decode(text))
            })
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("drafts").path]), players: players)
    }

    func open() async throws {
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        session.entityTransform.activate(in: session)
        var changed = try XCTUnwrap(session.entityTransform.pose(in: session))
        changed.position = SIMD3(20.125, 72.75, -9.375)
        changed.yaw = 45
        pose = changed
        session.entityTransform.update(changed, in: session)
        await session.entityTransform.waitUntilIdle()
    }

    func reopen() async throws {
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
    }

    func remove() { scenario.remove() }
}

private actor PlayerTransformGate {
    private let player: PlayerData
    private var held = false
    private var pending: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var writes = 0

    init(player: PlayerData) { self.player = player }

    func read() async -> FileCatalog<PlayerData> {
        if !held {
            held = true
            await withCheckedContinuation {
                pending = $0
                for waiter in waiters { waiter.resume() }
                waiters.removeAll()
            }
        }
        return FileCatalog(items: [player])
    }

    func waitUntilStarted() async {
        if pending != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
    func recordWrite() { writes += 1 }
}
