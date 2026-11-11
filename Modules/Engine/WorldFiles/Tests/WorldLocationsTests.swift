import Foundation
import XCTest

@testable import WorldFiles

final class WorldLocationsTests: XCTestCase {
    func testUnavailableRecentWorldRemainsVisibleAndDeduplicated() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-world-" + UUID().uuidString)
        let shortcuts = WorldLocations.discover(recent: [missing.path, missing.path])
        let world = try XCTUnwrap(shortcuts.first)
        XCTAssertEqual(world.url, missing)
        XCTAssertFalse(world.available)
        XCTAssertEqual(shortcuts.filter { $0.url == missing }.count, 1)
    }

    func testLevelDatAndFolderShortcutsShareOneAvailableWorld() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("world-shortcut-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let level = root.appendingPathComponent("level.dat")
        try Data().write(to: level)
        let shortcuts = WorldLocations.discover(recent: [level.path, root.path])
        XCTAssertEqual(shortcuts.first?.url.path, root.path)
        XCTAssertEqual(shortcuts.first?.available, true)
        XCTAssertEqual(shortcuts.filter { $0.url.path == root.path }.count, 1)
    }
}
