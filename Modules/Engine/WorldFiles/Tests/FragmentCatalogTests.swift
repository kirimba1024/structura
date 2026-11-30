import CryptoKit
import FileIO
import Formats
import Foundation
import WorldModel
import XCTest

@testable import WorldFiles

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

    func testLegacyDecodesTheSameBytesItChecksOnceForEachFile() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let fragment = root.appendingPathComponent("fragment.nbt")
        let footprint = root.appendingPathComponent("footprint.json")
        let object = BlockEntity(
            position: .zero,
            data: .compound(["id": .string("minecraft:chest"), "Typed": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.init(name: "minecraft:chest", properties: [:]), .air], indices: [0, 1], objects: [object])
        try StructureFormat.write(value, to: fragment)
        let mask: [[Any]] = [[[0, 0, 0], "80" + String(repeating: "00", count: 511)]]
        try JSONSerialization.data(withJSONObject: mask).write(to: footprint)
        var hashes: [String: String] = [:]
        for file in [fragment, footprint] {
            hashes[file.lastPathComponent] = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        }
        let metadata = root.appendingPathComponent("record.json")
        try write(["schema": 1, "files": hashes, "anchor": [0, 0, 0]], to: metadata)
        let item = FragmentItem(file: root, name: "Legacy", legacy: true)
        var reads: [String: Int] = [:]
        let record = try FragmentLibrary.loadLegacy(item) { file in
            reads[file.lastPathComponent, default: 0] += 1
            return try Data(contentsOf: file)
        }
        XCTAssertEqual(reads, ["record.json": 1, "fragment.nbt": 1, "footprint.json": 1])
        XCTAssertEqual(record.clipboard.state(.zero), value.state(.zero))
        XCTAssertEqual(record.clipboard.indices.last, BlockClipboard.omitted)
        XCTAssertEqual(record.clipboard.objects.first?.data["Typed"], object.data["Typed"])
        XCTAssertEqual(record.clipboard.objects.first?.data["Empty"], object.data["Empty"])
        hashes[footprint.lastPathComponent] = nil
        try write(["schema": 1, "files": hashes, "anchor": [0, 0, 0]], to: metadata)
        XCTAssertThrowsError(try FragmentLibrary.load(item)) { XCTAssertTrue($0.localizedDescription.contains("checksum")) }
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

    func testNativeCatalogOnlyDecodesNewOrChangedRecords() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("absent")
        let stable = root.appendingPathComponent("Stable.json")
        let changed = root.appendingPathComponent("Changed.json")
        let removed = root.appendingPathComponent("Removed.json")
        let damaged = root.appendingPathComponent("Damaged.json")
        for file in [stable, changed, removed, damaged] {
            try write(["format": 1, "name": "Old", "tags": ["One"]], to: file)
        }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: changed.path)
        let originalSize = try Data(contentsOf: changed).count
        var reads: [URL] = []
        func scan(reusing previous: [FragmentItem] = []) throws -> FileCatalog<FragmentItem> {
            reads.removeAll()
            return try FragmentLibrary.catalog(
                at: root, legacy: legacy, reusing: previous,
                readNative: { file in
                    reads.append(file)
                    return try BoundedFile.map(file, limit: IOLimits.structureBytes, reason: "Oversized fragment")
                })
        }
        let first = try scan()
        XCTAssertEqual(first.items.count, 4)
        XCTAssertEqual(Set(reads.map(\.path)), Set([stable, changed, removed, damaged].map(\.path)))
        let unchanged = try scan(reusing: first.items)
        XCTAssertEqual(unchanged.items.sorted { $0.id < $1.id }, first.items.sorted { $0.id < $1.id })
        XCTAssertTrue(reads.isEmpty)

        let replacement = try JSONSerialization.data(withJSONObject: ["format": 1, "name": "New", "tags": ["Two"]], options: .sortedKeys)
        XCTAssertEqual(replacement.count, originalSize)
        try replacement.write(to: changed, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: changed.path)
        try FileManager.default.removeItem(at: removed)
        let updated = try scan(reusing: unchanged.items)
        XCTAssertEqual(reads.map(\.path), [changed.path])
        XCTAssertEqual(updated.items.count, 3)
        XCTAssertTrue(updated.issues.isEmpty)
        let updatedItem = try XCTUnwrap(updated.items.first { $0.file.path == changed.path })
        XCTAssertEqual(updatedItem.name, "New")
        XCTAssertEqual(updatedItem.tags, ["Two"])
        XCTAssertEqual(updatedItem.attributes?.modified, date)
        XCTAssertEqual(updatedItem.attributes?.size, originalSize)
        XCTAssertFalse(updated.items.contains { $0.file.path == removed.path })

        try Data("broken".utf8).write(to: damaged, options: .atomic)
        let partial = try scan(reusing: updated.items)
        XCTAssertEqual(reads.map(\.path), [damaged.path])
        XCTAssertEqual(partial.issues.map { $0.file.path }, [damaged.path])
        XCTAssertEqual(partial.items.count, 2)
        XCTAssertFalse(partial.items.contains { $0.file.path == damaged.path })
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
