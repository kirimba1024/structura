import Foundation
import XCTest

@testable import WorldFiles

final class WorldLocationsTests: XCTestCase {
    private let noSaves = FileManager.default.temporaryDirectory.appendingPathComponent("no-saves-" + UUID().uuidString, isDirectory: true)

    func testUnavailableRecentWorldRemainsVisibleAndDeduplicated() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-world-" + UUID().uuidString)
        let listing = WorldLocations.discover(recent: [missing.path, missing.path], in: noSaves)
        XCTAssertTrue(try listing.discovered.get().isEmpty)
        let shortcuts = listing.recent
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
        let shortcuts = WorldLocations.discover(recent: [level.path, root.path], in: noSaves).recent
        XCTAssertEqual(shortcuts.first?.url.path, root.path)
        XCTAssertEqual(shortcuts.first?.available, true)
        XCTAssertEqual(shortcuts.filter { $0.url.path == root.path }.count, 1)
    }

    func testWorldNamedLevelDatKeepsItsAddressForOpenAndLocate() throws {
        let saves = FileManager.default.temporaryDirectory.appendingPathComponent("world-shortcut-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: saves) }
        let world = try makeWorld(at: saves.appendingPathComponent("level.dat", isDirectory: true))
        let level = world.appendingPathComponent("level.dat")
        let listing = WorldLocations.discover(recent: [level.path, world.path, saves.path], in: saves)
        XCTAssertEqual(listing.recent.map(\.id), [world.path, saves.path])
        XCTAssertEqual(listing.recent.map(\.available), [true, false])
        XCTAssertEqual(try listing.discovered.get().map(\.id), [world.path])

        try FileManager.default.removeItem(at: world)
        let missing = WorldLocations.discover(recent: [world.path, level.path], in: saves)
        XCTAssertEqual(missing.recent.map(\.id), [world.path, level.path])
        XCTAssertEqual(missing.recent.map(\.available), [false, false])
        XCTAssertTrue(try missing.discovered.get().isEmpty)
    }

    func testLegacyAndCustomDimensionShortcutsKeepOneOwningWorld() throws {
        let root = try makeWorld()
        defer { try? FileManager.default.removeItem(at: root) }
        let dimensions = [
            "DIM-1", "DIM1", "dimensions/example/caves/deep", "dimensions/example/" + Array(repeating: "nested", count: 16).joined(separator: "/"),
        ].map { root.appendingPathComponent($0) }
        for dimension in dimensions { try FileManager.default.createDirectory(at: dimension, withIntermediateDirectories: true) }
        let listing = WorldLocations.discover(recent: dimensions.map(\.path) + [root.appendingPathComponent("level.dat").path, root.path], in: noSaves)
        XCTAssertEqual(listing.recent.map(\.id), [root.path])
        XCTAssertEqual(listing.recent.first?.url.path, root.path)
        XCTAssertEqual(listing.recent.first?.available, true)
        XCTAssertEqual(listing.recent.filter { $0.url.path == root.path }.count, 1)
        XCTAssertFalse(listing.recent.contains { $0.url.path.hasPrefix(root.path + "/") })
    }

    func testMissingDimensionKeepsItsLocateAddressBesideTheOwningWorld() throws {
        let root = try makeWorld()
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("dimensions/example/moved", isDirectory: true)
        let listing = WorldLocations.discover(recent: [missing.path, root.path], in: noSaves)
        XCTAssertEqual(listing.recent.map(\.id), [missing.path, root.path])
        XCTAssertEqual(listing.recent.map(\.available), [false, true])
    }

    func testSplitServerDimensionsShareTheOverworldShortcut() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("split-shortcut-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try makeWorld(at: folder.appendingPathComponent("Server"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("region"), withIntermediateDirectories: true)
        let nether = try makeWorld(at: folder.appendingPathComponent("Server_nether"))
        let end = try makeWorld(at: folder.appendingPathComponent("Server_the_end"))
        for (world, dimension) in [(nether, "DIM-1"), (end, "DIM1")] {
            try FileManager.default.createDirectory(at: world.appendingPathComponent(dimension + "/region"), withIntermediateDirectories: true)
        }
        let listing = WorldLocations.discover(recent: [nether.path, nether.appendingPathComponent("DIM-1").path, end.path, root.path], in: noSaves)
        XCTAssertEqual(listing.recent.map(\.id), [root.path])
        XCTAssertEqual(listing.recent.first?.url.path, root.path)
        XCTAssertEqual(listing.recent.first?.name, "Server")
        XCTAssertFalse(listing.recent.contains { $0.url.path == nether.path || $0.url.path == end.path })
    }

    func testAWorldNamedLikeADimensionKeepsItsOwnIdentity() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("named-shortcut-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try makeWorld(at: folder.appendingPathComponent("DIM1"))
        let listing = WorldLocations.discover(recent: [root.path], in: noSaves)
        XCTAssertEqual(listing.recent.map(\.id), [root.path])
        XCTAssertEqual(listing.recent.first?.url.path, root.path)
        XCTAssertTrue(listing.recent.first?.available == true)
    }

    func testBrokenSavesLinkReportsAReadFailureAlongsideRecentWorlds() throws {
        let root = try makeWorld()
        defer { try? FileManager.default.removeItem(at: root) }
        let saves = root.appendingPathComponent("saves")
        try FileManager.default.createSymbolicLink(at: saves, withDestinationURL: noSaves)
        let listing = WorldLocations.discover(recent: [root.path], in: saves)
        XCTAssertEqual(listing.recent.map(\.id), [root.path])
        XCTAssertThrowsError(try listing.discovered.get())
    }

    private func makeWorld(at location: URL? = nil) throws -> URL {
        let root = location ?? FileManager.default.temporaryDirectory.appendingPathComponent("world-shortcut-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("level.dat"))
        return root
    }
}
