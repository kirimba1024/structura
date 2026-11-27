import Foundation
import WorldFiles
import WorldModel
import XCTest

final class FragmentCatalogTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ fields: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: fields, options: .sortedKeys).write(to: file)
    }

    func testCatalogueListsMetadataBeforeTheSelectedPayloadIsValidated() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("saved.json")
        try write(
            ["format": 1, "name": "Saved room", "tags": ["Village", "Reusable"], "clipboard": ["unreadable": true]], to: file)
        let original = try Data(contentsOf: file)
        let catalog = try FragmentLibrary.catalog(at: root, legacy: root.appendingPathComponent("absent"))
        XCTAssertTrue(catalog.issues.isEmpty)
        let item = try XCTUnwrap(catalog.items.first)
        XCTAssertEqual(catalog.items.count, 1)
        XCTAssertEqual(item.name, "Saved room")
        XCTAssertEqual(item.tags, ["Village", "Reusable"])
        XCTAssertFalse(item.legacy)
        XCTAssertThrowsError(try FragmentLibrary.load(item))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testInvalidMetadataAndBrokenJSONRemainIndividualIssues() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let fields: [String: Any] = ["format": 1, "name": "Valid", "tags": ["Tag"]]
        try write(fields, to: root.appendingPathComponent("valid.json"))
        let invalid: [(String, Any)] = [
            ("format", 2), ("name", " \n "), ("name", String(repeating: "a", count: 121)),
            ("tags", Array(repeating: "Tag", count: 33)), ("tags", [String(repeating: "a", count: 81)]), ("tags", "Tag"),
        ]
        for (index, value) in invalid.enumerated() {
            var changed = fields
            changed[value.0] = value.1
            try write(changed, to: root.appendingPathComponent("invalid-\(index).json"))
        }
        try Data("{\"format\":1,\"name\":\"Broken\",\"tags\":[],\"clipboard\":[}".utf8)
            .write(to: root.appendingPathComponent("broken.json"))
        let catalog = try FragmentLibrary.catalog(at: root, legacy: root.appendingPathComponent("absent"))
        XCTAssertEqual(catalog.items.map(\.name), ["Valid"])
        XCTAssertEqual(catalog.issues.count, invalid.count + 1)
        XCTAssertEqual(Set(catalog.issues.map(\.file)).count, catalog.issues.count)
    }

    func testCatalogueRejectsOversizedFilesAndCancellationWithoutReadingPayload() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("oversized.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: (64 << 20) + 1)
        try handle.close()
        let catalog = try FragmentLibrary.catalog(at: root, legacy: root.appendingPathComponent("absent"))
        XCTAssertTrue(catalog.items.isEmpty)
        XCTAssertEqual(catalog.issues.map { $0.file.lastPathComponent }, [file.lastPathComponent])
        XCTAssertTrue(catalog.issues[0].message.contains("64 MiB"))
        XCTAssertThrowsError(try FragmentLibrary.catalog(at: root, legacy: root.appendingPathComponent("absent"), check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testUnrelatedNativeEntriesUseTheSameVisitBudgetAsLegacyRecords() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let seed = root.appendingPathComponent("seed")
        try Data().write(to: seed)
        for index in 0..<FragmentLibrary.itemLimit {
            try FileManager.default.linkItem(at: seed, to: saved.appendingPathComponent(String(index)))
        }
        let legacy = root.appendingPathComponent("legacy")
        let entry = legacy.appendingPathComponent("old")
        let version = String(repeating: "a", count: 32)
        let bundle = entry.appendingPathComponent(version)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try write(["current": version], to: entry.appendingPathComponent("current.json"))
        let record = bundle.appendingPathComponent("record.json")
        try write(["schema": 1, "name": "Legacy room"], to: record)
        let bytes = try Data(contentsOf: record)
        let limited = try FragmentLibrary.catalog(at: saved, legacy: legacy)
        XCTAssertTrue(limited.items.isEmpty)
        XCTAssertTrue(limited.issues.isEmpty)
        XCTAssertTrue(limited.limited)
        let available = try FragmentLibrary.catalog(at: root.appendingPathComponent("missing"), legacy: legacy)
        XCTAssertEqual(available.items.map(\.name), ["Legacy room"])
        XCTAssertTrue(available.issues.isEmpty)
        XCTAssertFalse(available.limited)
        XCTAssertEqual(try Data(contentsOf: record), bytes)
    }

    func testOneHundredEntryCatalogueCostAgainstFullClipboardLoading() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(32, 32, 32), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: 0, count: 32_768), objects: [])
        let record = FragmentRecord(name: "Stone room", tags: ["Reusable"], anchor: .zero, clipboard: value)
        let file = try FragmentLibrary.save(record, to: root)
        var files = [file]
        for index in 1..<100 {
            let next = root.appendingPathComponent("\(index).json")
            try FileManager.default.linkItem(at: file, to: next)
            files.append(next)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let catalog = try FragmentLibrary.catalog(at: root, legacy: root.appendingPathComponent("absent"))
        let metadataSeconds = ProcessInfo.processInfo.systemUptime - start
        XCTAssertEqual(catalog.items.count, 100)
        XCTAssertTrue(catalog.issues.isEmpty)
        let beforeFullLoad = ProcessInfo.processInfo.systemUptime
        for file in files {
            let loaded = try FragmentLibrary.load(file)
            XCTAssertEqual(loaded.clipboard.indices.count, value.indices.count)
        }
        let payloadSeconds = ProcessInfo.processInfo.systemUptime - beforeFullLoad
        let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        print("Fragment catalogue: entries=100 cells=32768 bytes=\(bytes) metadataSeconds=\(metadataSeconds) fullLoadSeconds=\(payloadSeconds)")
    }
}
