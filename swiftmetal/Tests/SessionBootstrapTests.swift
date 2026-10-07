import AppKit
import XCTest
@testable import Structura

final class SessionBootstrapTests: XCTestCase {
    @MainActor func testSessionsUseInjectedPreferencesAndJournalWithoutSharingDefaults() async throws {
        let options = try LaunchOptions(["--no-cache"])
        let preferences = WorkspacePreferences(),issues = IssueLog(directory: nil)
        preferences.view.ambientOcclusion = false
        preferences.map.radius = 12
        let session = EditorSession(options: options,preferences: preferences,issues: issues)
        let other = EditorSession(options: options)
        XCTAssertTrue(session.preferences === preferences)
        XCTAssertTrue(session.issues === issues)
        XCTAssertFalse(session.viewOptions.ambientOcclusion)
        XCTAssertEqual(session.maps.radius,12)
        XCTAssertTrue(other.viewOptions.ambientOcclusion)
        XCTAssertEqual(other.maps.radius,8)
        session.viewOptions.faceShading = false
        session.maps.radius = 20
        session.maps.creatures = .dots
        session.issues.report("Session issue")
        XCTAssertFalse(preferences.view.faceShading)
        XCTAssertEqual(preferences.map.radius,20)
        XCTAssertEqual(preferences.map.creatures,.dots)
        XCTAssertEqual(issues.issues.map(\.text),["Session issue"])
        XCTAssertTrue(other.issues.issues.isEmpty)
        XCTAssertNil(other.issues.journal)
        await session.shutdown()
        await other.shutdown()
    }

    @MainActor func testHostedBootstrapDisablesWindowAndPersistentJournalExplicitly() async throws {
        let delegate = ApplicationDelegate(options: try LaunchOptions(["--no-cache"]),launchesInterface: false)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        XCTAssertNil(delegate.session.dialogs.window)
        XCTAssertNil(delegate.session.issues.journal)
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        await delegate.session.shutdown()
    }
}
