import Foundation
import WorldFiles
import XCTest

final class DirectoryCatalogTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testLimitStopsAtDirectEntriesIncludingHiddenAndUnrelatedFiles() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["saved.json", ".hidden", "unrelated.txt", "nested"]
        for name in names.dropLast() { try Data().write(to: root.appendingPathComponent(name)) }
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appendingPathComponent("child.json"))
        let complete = try FileCatalog<URL>.directory(root, limit: names.count)
        XCTAssertEqual(Set(complete.items.map(\.lastPathComponent)), Set(names))
        XCTAssertTrue(complete.issues.isEmpty)
        XCTAssertFalse(complete.limited)
        let partial = try FileCatalog<URL>.directory(root, limit: 2)
        XCTAssertEqual(partial.items.count, 2)
        XCTAssertEqual(Set(partial.items).count, 2)
        XCTAssertTrue(Set(partial.items).isSubset(of: Set(complete.items)))
        XCTAssertTrue(partial.issues.isEmpty)
        XCTAssertTrue(partial.limited)
    }

    func testAnExhaustedSharedBudgetDistinguishesAnEmptyDirectory() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = try FileCatalog<URL>.directory(root, limit: 0)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertTrue(empty.issues.isEmpty)
        XCTAssertFalse(empty.limited)
        try Data().write(to: root.appendingPathComponent("one.json"))
        let full = try FileCatalog<URL>.directory(root, limit: 0)
        XCTAssertTrue(full.items.isEmpty)
        XCTAssertTrue(full.issues.isEmpty)
        XCTAssertTrue(full.limited)
    }

    func testCancellationBeforeAndDuringEnumerationPropagates() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["one", "two", "three"] { try Data().write(to: root.appendingPathComponent(name)) }
        XCTAssertThrowsError(try FileCatalog<URL>.directory(root, limit: 3) { throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
        var checks = 0
        XCTAssertThrowsError(
            try FileCatalog<URL>.directory(root, limit: 3) {
                checks += 1
                if checks == 3 { throw CancellationError() }
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 3)
    }

    func testMissingOptionalDirectoryIsEmptyWhileAFileOrBrokenLinkIsAnIssue() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("missing")
        let empty = try FileCatalog<URL>.directory(missing, limit: 2)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertTrue(empty.issues.isEmpty)
        XCTAssertFalse(empty.limited)
        let file = root.appendingPathComponent("file")
        try Data("unchanged".utf8).write(to: file)
        let broken = root.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: missing)
        for invalid in [file, broken] {
            let result = try FileCatalog<URL>.directory(invalid, limit: 2)
            XCTAssertTrue(result.items.isEmpty)
            XCTAssertEqual(result.issues.map(\.file), [invalid])
            XCTAssertFalse(result.limited)
        }
        XCTAssertEqual(try Data(contentsOf: file), Data("unchanged".utf8))
    }

    func testDirectoryAliasKeepsLogicalEntryPathsAndDoesNotFollowChildLinks() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try Data().write(to: saved.appendingPathComponent("one.json"))
        let external = root.appendingPathComponent("external")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try Data().write(to: external.appendingPathComponent("child.json"))
        try FileManager.default.createSymbolicLink(at: saved.appendingPathComponent("child-link"), withDestinationURL: external)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: saved)
        let result = try FileCatalog<URL>.directory(alias, limit: 2)
        XCTAssertEqual(Set(result.items.map(\.lastPathComponent)), Set(["one.json", "child-link"]))
        XCTAssertTrue(result.items.allSatisfy { $0.deletingLastPathComponent().path == alias.path })
        XCTAssertTrue(result.issues.isEmpty)
        XCTAssertFalse(result.limited)
    }
}
