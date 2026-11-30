import Concurrency
import Formats
import Foundation
import TestSupport
import Workshop
import WorldFiles
import WorldModel
import XCTest

final class StructureLibraryTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private var value: BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: [.max, 0, .max], objects: [],
            entities: [
                .compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
                    "Pos": .list(type: 6, [.double(1.5), .double(0), .double(0.5)]),
                    "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                ])
            ])
    }

    @MainActor func testSavedCopiesAndStructureFilesShareSearchWithoutLosingTheirMetadataOrMarks() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = root.appendingPathComponent("files")
        let saved = root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let file = files.appendingPathComponent("House.nbt")
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: value.palette, indices: [0], objects: [])
        try StructureFormat.write(block, to: file)
        let record = FragmentRecord(name: "Tower", tags: ["Castle", "Reusable"], anchor: .init(x: 1, y: 0, z: 0), clipboard: value)
        let copyFile = try FragmentLibrary.save(record, to: saved)
        let bytes = try Data(contentsOf: copyFile)
        let original = try Data(contentsOf: file)
        let collection = StructureCollection(store: CollectionNotesStore(directory: nil), work: .inventory)
        collection.configureSavedCopies(directory: saved, legacy: root.appendingPathComponent("legacy"))
        collection.load(files)
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.matches.count, 2)
        let copy = try XCTUnwrap(collection.matches.first { $0.savedCopy != nil })
        let structure = try XCTUnwrap(collection.matches.first { $0.savedCopy == nil })
        XCTAssertEqual(copy.name, "Tower")
        XCTAssertEqual(copy.tags, record.tags)
        collection.mark(CollectionNote(review: .good, inPack: true), for: structure.id)
        await collection.waitUntilIdle()
        collection.filter = .good
        XCTAssertEqual(collection.matches, [structure])
        collection.format = CollectionEntry.savedFormat
        XCTAssertFalse(collection.canFilterByReview)
        XCTAssertEqual(collection.matches, [copy])
        collection.query = "tower castle reusable"
        XCTAssertEqual(collection.matches, [copy])
        collection.query = "house"
        XCTAssertTrue(collection.matches.isEmpty)
        collection.query = ""
        collection.format = ""
        XCTAssertTrue(collection.canFilterByReview)
        XCTAssertEqual(collection.filter, .good)
        XCTAssertEqual(collection.matches, [structure])
        let loaded = try FragmentLibrary.readStructure(copy.file, saved: copy.savedCopy)
        XCTAssertEqual(loaded.clipboard.indices, value.indices)
        XCTAssertEqual(loaded.clipboard.entities, value.entities)
        XCTAssertEqual(loaded.anchor, record.anchor)
        XCTAssertEqual(loaded.tags, record.tags)
        XCTAssertEqual(try Data(contentsOf: copyFile), bytes)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testMissingSavedFolderIsAnEmptyLibraryAndDamagedRecordsStayVisibleAsIssues() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = root.appendingPathComponent("saved")
        let legacy = root.appendingPathComponent("legacy")
        let empty = try StructureCollectionIndex.scan(saved, savedDirectory: saved, legacyDirectory: legacy)
        XCTAssertTrue(empty.entries.isEmpty)
        XCTAssertTrue(empty.issues.isEmpty)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let bad = saved.appendingPathComponent("broken.json")
        let bytes = Data("broken".utf8)
        try bytes.write(to: bad)
        let partial = try StructureCollectionIndex.scan(saved, savedDirectory: saved, legacyDirectory: legacy)
        XCTAssertTrue(partial.entries.isEmpty)
        XCTAssertEqual(partial.issues.count, 1)
        XCTAssertTrue(partial.issues[0].contains(bad.path))
        XCTAssertEqual(try Data(contentsOf: bad), bytes)
    }

    func testSavedCopyUsesTheBoundedThumbnailPipelineWithoutRewritingItsRecord() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let record = FragmentRecord(name: "Stone", tags: [], anchor: .init(x: 1, y: 0, z: 0), clipboard: value)
        let file = try FragmentLibrary.save(record, to: root)
        let bytes = try Data(contentsOf: file)
        let item = FragmentItem(file: file, name: record.name, legacy: false)
        let entry = CollectionEntry(id: "saved/stone", file: file, bytes: bytes.count, modified: nil, savedCopy: item)
        let preview = try StructureCollectionPreview.render(entry, TestResources.materials(), {})
        XCTAssertEqual(preview.size, value.size)
        XCTAssertEqual(preview.sourceDataVersion, 3955)
        XCTAssertEqual(preview.image?.width, 128)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, TestResources.materials(), { throw CancellationError() }))
    }
}
