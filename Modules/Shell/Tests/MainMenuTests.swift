import AppKit
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MainMenuTests: XCTestCase {
    func testMenusReleaseTheirSessionsAfterRebuildingEverySection() throws {
        for _ in 0..<3 {
            weak var releasedMenu: ApplicationMenu?
            weak var releasedSession: DocumentSession?
            try autoreleasepool {
                let session = DocumentSession(options: try LaunchOptions([]))
                let menus = ApplicationMenu(session: session)
                releasedSession = session
                releasedMenu = menus
                for item in menus.root.items {
                    if let menu = item.submenu { menus.refresh(menu) }
                }
            }
            XCTAssertNil(releasedMenu)
            XCTAssertNil(releasedSession)
        }
    }

    func testMainMenuClosesTheDocumentWithoutQuittingAndAnotherDocumentCanOpen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let old = fixture.session
        let editing = try XCTUnwrap(old.editing)
        let delegate = ApplicationDelegate(session: old)
        let bytes = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        XCTAssertTrue(editing.hasUnsavedChanges)
        var terminations = 0
        old.exit.terminate = { terminations += 1 }
        old.exit.request()
        old.exit.mainMenu()
        await old.exit.waitForSaving()
        XCTAssertEqual(terminations, 0)
        XCTAssertTrue(old.exit.closed)
        XCTAssertTrue(old.closing)
        let fresh = delegate.session
        XCTAssertFalse(fresh === old)
        XCTAssertNil(fresh.editing)
        XCTAssertNil(fresh.sheet)
        XCTAssertFalse(fresh.exit.closed)
        XCTAssertFalse(fresh.closing)
        XCTAssertFalse(fresh.exit.canReturnToMainMenu)
        XCTAssertTrue(fresh.application.pendingChanges.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        fresh.open(fixture.file)
        await fresh.waitForOpening()
        XCTAssertNotNil(fresh.editing)
        XCTAssertTrue(fresh.exit.canReturnToMainMenu)
        XCTAssertFalse(fresh.editing?.hasUnsavedChanges == true)
        await fresh.shutdown()
    }

    func testSaveThenMainMenuPreservesWritesAndUsesTheSamePreferences() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let old = fixture.session
        let editing = try XCTUnwrap(old.editing)
        let delegate = ApplicationDelegate(session: old)
        old.exit.terminate = { XCTFail("Returning to the main menu must keep Structura open") }
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        old.exit.request()
        old.exit.saveFiles()
        await old.exit.waitForSaving()
        XCTAssertTrue(delegate.session === old)
        XCTAssertEqual(old.sheet, .exit)
        XCTAssertFalse(old.exit.hasUnsavedDocumentChanges)
        old.exit.mainMenu()
        await old.exit.waitForSaving()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        XCTAssertTrue(delegate.session.preferences === old.preferences)
        XCTAssertTrue(delegate.session.issues === old.issues)
        await delegate.session.shutdown()
    }

    func testInvalidInputAndTemplateDraftStayAvailableUntilExplicitDiscard() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let old = fixture.session
        let delegate = ApplicationDelegate(session: old)
        old.exit.terminate = { XCTFail("Returning to the main menu must keep Structura open") }
        old.openTemplateFields()
        old.individual.choose("minecraft:diamond", kind: .item, in: old)
        await old.individual.waitUntilIdle()
        let draft = try XCTUnwrap(old.individual.draft)
        draft.count.edit("bad")
        old.exit.request()
        old.exit.mainMenu(save: true)
        XCTAssertTrue(old.exit.error.contains("explicit discard"))
        XCTAssertTrue(delegate.session === old)
        XCTAssertFalse(old.closing)
        old.exit.continueEditing()
        XCTAssertTrue(old.individual.draft === draft)
        XCTAssertEqual(draft.count.text, "bad")
        old.exit.request()
        old.exit.mainMenu(discardTemplates: true)
        await old.exit.waitForSaving()
        XCTAssertFalse(delegate.session === old)
        XCTAssertTrue(delegate.session.application.pendingChanges.isEmpty)
        await delegate.session.shutdown()
    }

    func testMainMenuWaitsForAnAcceptedSaveBehindAnEdit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let old = fixture.session
        let editing = try XCTUnwrap(old.editing)
        let delegate = ApplicationDelegate(session: old)
        old.exit.terminate = { XCTFail("Returning to the main menu must keep Structura open") }
        let gate = MainMenuSaveGate()
        let started = expectation(description: "Edit held before its accepted save")
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in
            started.fulfill()
            await gate.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        editing.save()
        XCTAssertTrue(editing.hasAcceptedWrites)
        old.exit.mainMenu()
        XCTAssertTrue(old.exit.busy)
        XCTAssertTrue(delegate.session === old)
        await gate.release()
        await old.exit.waitForSaving()
        XCTAssertFalse(delegate.session === old)
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        await delegate.session.shutdown()
    }

    func testExitOffersMainMenuAsAnIndependentCompactAction() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let host = NSHostingView(rootView: ExitSheet(session: fixture.session).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 280)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        @MainActor func targets(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets) }
        let controls = targets(host)
        let menu = try XCTUnwrap(controls.first { $0.accessibilityHelp()?.hasPrefix("Main menu\n") == true })
        let quit = try XCTUnwrap(controls.first { $0.accessibilityHelp()?.hasPrefix("Quit\n") == true })
        XCTAssertEqual(menu.convert(menu.bounds, to: host).midY, quit.convert(quit.bounds, to: host).midY, accuracy: 0.5)
        XCTAssertTrue(host.bounds.contains(menu.convert(menu.bounds, to: host)))
        await fixture.session.shutdown()
    }
}

private actor MainMenuSaveGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false
    func wait() async { if !opened { await withCheckedContinuation { continuation = $0 } } }
    func release() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}
