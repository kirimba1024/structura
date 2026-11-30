import AppKit
import Concurrency
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditorSaveFeedbackTests: XCTestCase {
    func testPreviewAndAcceptedChangesKeepDistinctFeedbackUntilSaveAndHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.setApplyImmediately(false)
        let disk = try Data(contentsOf: fixture.file)
        var focusChanges = 0
        session.focusScene = { focusChanges += 1 }
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        let host = NSHostingView(rootView: ActionBar(session: session).unframed)
        host.frame.size = CGSize(width: ActionBar.width, height: 80)
        await waitForLayout(host)
        let frames = hints(in: host).map { $0.convert($0.bounds, to: host) }
        editing.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 0, z: 1)))
        editing.propose(erase: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        XCTAssertTrue(EditorSaveFeedback(session: session).detail.hasPrefix("No unsaved document changes."))
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(EditorSaveFeedback(session: session).unsaved)
        XCTAssertTrue(EditorSaveFeedback(session: session).detail.contains("accepted in memory"))
        await waitForLayout(host, when: { self.hints(in: host).contains { $0.accessibilityHelp()?.contains("accepted in memory") == true } })
        XCTAssertEqual(hints(in: host).map { $0.convert($0.bounds, to: host) }, frames)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        await waitForLayout(
            host,
            when: {
                self.hints(in: host).contains {
                    $0.accessibilityHelp()?.contains("No unsaved document changes.") == true
                        && $0.accessibilityHelp()?.hasSuffix("\nUnavailable: All changes are saved") == true
                }
            })
        XCTAssertEqual(hints(in: host).map { $0.convert($0.bounds, to: host) }, frames)
        XCTAssertNotEqual(try Data(contentsOf: fixture.file), disk)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(EditorSaveFeedback(session: session).unsaved)
        editing.redo()
        await editing.waitForAction()
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        XCTAssertEqual(focusChanges, 0)
        await session.shutdown()
    }

    func testNewIsolateAndUnappliedObjectInputAreVisibleWithoutChangingTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let disk = try Data(contentsOf: fixture.file)
        _ = editing.objectModel.dataInput.install(.block(.zero), revision: editing.documentRevision, text: "{}", reload: false)
        editing.objectModel.dataInput.blockText = "{Custom: 1}"
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        XCTAssertTrue(EditorSaveFeedback(session: session).detail.hasPrefix("Apply or cancel the current data operation"))
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let local = try XCTUnwrap(child.editing)
        XCTAssertFalse(local.statusModel.isDirty)
        XCTAssertFalse(EditorSaveFeedback(session: child).unsaved)
        XCTAssertTrue(EditorSaveFeedback(session: child).detail.contains("first file"))
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        await session.shutdown()
    }

    func testPlayerFeedbackDoesNotBorrowDocumentSaveProgressOrWarning() async throws {
        let profile = try PlayerSaveScenario(nested: false, rich: true)
        defer { profile.remove() }
        let input = URL(fileURLWithPath: profile.player.world.path, isDirectory: false)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(input, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        XCTAssertEqual(session.players.world, profile.player.world)
        await session.players.reload()
        await session.players.choose(profile.player.id)
        session.openPlayerDataEditor()
        let originalText = session.players.text
        let progress = LoadingProgress(name: "Save", step: LoadingStep(title: "Saving document"))
        editing.statusModel.saveProgress = progress
        editing.statusModel.saveNotice = "Document save refused"
        let document = EditorSaveFeedback(editing: editing)
        XCTAssertTrue(document.progress === progress)
        XCTAssertEqual(document.notice, "Document save refused")
        XCTAssertEqual(session.saveOwner, .player(profile.player.id))
        XCTAssertFalse(EditorSaveFeedback(session: session).unsaved)
        session.players.text = try SNBT.encode(profile.updated)
        let pending = EditorSaveFeedback(session: session)
        XCTAssertFalse(pending.unsaved)
        XCTAssertTrue(pending.detail.hasPrefix("Current player input awaits"))
        XCTAssertNil(pending.progress)
        XCTAssertNil(pending.notice)
        let host = NSHostingView(rootView: ActionBar(session: session).unframed)
        host.frame.size = CGSize(width: ActionBar.width, height: 80)
        await waitForLayout(host, when: { self.saveHint(in: host)?.contains(pending.detail) == true })
        let before = hints(in: host).map { $0.convert($0.bounds, to: host) }

        let historyCursor = editing.statusModel.history.cursor
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        let player = EditorSaveFeedback(session: session)
        XCTAssertTrue(player.unsaved)
        XCTAssertTrue(player.detail.hasPrefix("Unsaved player changes."))
        XCTAssertNil(player.progress)
        XCTAssertNil(player.notice)
        await waitForLayout(host, when: { self.saveHint(in: host)?.contains(player.detail) == true })
        XCTAssertFalse(try XCTUnwrap(saveHint(in: host)).contains("Document save refused"))
        XCTAssertEqual(hints(in: host).map { $0.convert($0.bounds, to: host) }, before)

        XCTAssertEqual(editing.historyReadiness?.isPending, false)
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label), ["Edit player data · \(profile.player.name)"])
        XCTAssertFalse(session.players.inputBusy)
        XCTAssertEqual(editing.statusModel.history.cursor, historyCursor + 1)
        XCTAssertNil(EditorCommand.undo.disabledReason(in: session))
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, originalText)
        await waitForLayout(
            host,
            when: {
                self.saveHint(in: host)?.contains("No unsaved player changes.") == true
                    && self.saveHint(in: host)?.hasSuffix("\nUnavailable: All player changes are saved") == true
            }
        )
        XCTAssertEqual(hints(in: host).map { $0.convert($0.bounds, to: host) }, before)
        XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
        editing.statusModel.saveProgress = nil
        editing.statusModel.saveNotice = nil
        await session.shutdown()
    }

    private func hints(in view: NSView) -> [HoverHintTarget] {
        ((view as? HoverHintTarget).map { [$0] } ?? []) + view.subviews.flatMap { hints(in: $0) }
    }

    private func saveHint(in view: NSView) -> String? {
        hints(in: view).compactMap { $0.accessibilityHelp() }.first { $0.hasPrefix("Save player ·") }
    }

}
