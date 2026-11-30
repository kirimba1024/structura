import Document
import Editing
import Formats
import Foundation
import Streaming
import WorldFiles
import WorldModel
import XCTest

@MainActor final class StructureBoundsEntityTests: XCTestCase {
    func testPassengerMarksTrimAndSaveRemovesAndRestoresTheWholeTreeInEitherStorageColumn() async throws {
        for rootX in [14.5, 16.5] {
            let fixture = try BoundsEntityFixture(rootX: rootX)
            defer { fixture.remove() }
            let editing = fixture.editing
            let document = editing.document
            let original = fixture.source.bounds
            let kept = BlockSelection(original.lower, original.upper.replacing(.x, with: 14))
            let slice = BlockSelection(original.lower.replacing(.x, with: 15), original.upper)
            let storage = ColumnAddress(x: Int(rootX) / 16, z: 0)
            XCTAssertEqual(fixture.source.columns[storage]?.entities.map(\.id), ["minecraft:pig", "minecraft:chicken"])
            let bytes = try Data(contentsOf: fixture.source.file)
            await editing.refreshStatus()
            editing.prepareStructureBounds()
            await editing.waitForAction()
            let bounds = try XCTUnwrap(editing.currentStructureBounds)
            XCTAssertEqual(bounds.occupied?.upper.x, 15)
            XCTAssertEqual(bounds.keepingContents(kept), original)
            editing.proposeStructureBounds(kept, accepting: true)
            XCTAssertNil(editing.structureBoundsEditor.draft)

            editing.structureBoundsEditor.setTrimming(true)
            editing.proposeStructureBounds(kept, accepting: true)
            XCTAssertEqual(editing.documentBounds, original)
            XCTAssertTrue(editing.structureBoundsEditor.removesContents)
            XCTAssertEqual(editing.structureBoundsEditor.outside, [slice])
            XCTAssertEqual(try Data(contentsOf: fixture.source.file), bytes)
            let before = await document.history()
            XCTAssertTrue(before.entries.isEmpty)

            editing.applyStructureBounds()
            await editing.waitForDataChange()
            XCTAssertEqual(editing.documentBounds, kept)
            let history = await document.history()
            XCTAssertEqual(history.entries.map(\.label), ["Trim structure"])
            try await editing.saveAccepted()
            let trimmed = try StructureSource(file: fixture.source.file)
            XCTAssertEqual(trimmed.bounds, kept)
            XCTAssertEqual(trimmed.clipboard.entities, [fixture.outside])
            XCTAssertEqual(trimmed.clipboard.state(.zero)?.name, "minecraft:stone")

            editing.undo()
            await editing.waitForDataChange()
            editing.prepareStructureBounds()
            await editing.waitForAction()
            XCTAssertEqual(editing.currentStructureBounds?.occupied?.upper.x, 15)
            XCTAssertEqual(editing.documentBounds, original)
            try await editing.saveAccepted()
            let restored = try StructureSource(file: fixture.source.file)
            XCTAssertEqual(restored.bounds, original)
            let restoredRoots = try XCTUnwrap(EntityIdentity.indexed(restored.clipboard.entities ?? []))
            XCTAssertEqual(restoredRoots, try XCTUnwrap(EntityIdentity.indexed([fixture.root, fixture.outside])))
            let undone = await document.history()
            XCTAssertEqual(undone.cursor, 0)
            await editing.finish()
        }
    }

    func testGrowingTheFrameBringsFormerlyExternalRootsIntoTheResizeLimit() async throws {
        let fixture = try BoundsEntityFixture(rootX: 16.5)
        defer { fixture.remove() }
        let document = fixture.editing.document
        let original = try await document.structureBoundsSnapshot()
        XCTAssertEqual(original.occupied?.upper.x, 15)
        let grown = BlockSelection(original.bounds.lower, original.bounds.upper.replacing(.x, with: 16))
        _ = try await document.resizeStructure(to: grown, revision: original.revision, trimming: false, id: UUID())
        let next = try await document.structureBoundsSnapshot()
        XCTAssertEqual(next.bounds, grown)
        XCTAssertEqual(next.occupied?.upper.x, 16)
        XCTAssertEqual(next.keepingContents(original.bounds), grown)
        await fixture.editing.finish()
    }
}

@MainActor private struct BoundsEntityFixture {
    let folder: URL
    let source: StructureSource
    let root: NBT
    let outside: NBT
    let editing: EditingSession

    init(rootX: Double) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Room.nbt")
        let passenger = NBT.compound(Self.entityFields("minecraft:chicken", id: 2, x: 15.5, y: 1))
        var vehicle = Self.entityFields("minecraft:pig", id: 1, x: rootX, y: 0.5)
        vehicle["Passengers"] = .list(type: 10, [passenger])
        root = .compound(vehicle)
        outside = .compound(Self.entityFields("minecraft:pig", id: 3, x: -0.5, y: 0.5))
        var blocks = Array(repeating: UInt32(0), count: 64)
        blocks[0] = 1
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(16, 2, 2), palette: [.air, try BlockCatalog.resolve("stone")], indices: blocks, objects: [],
            entities: [root, outside])
        try StructureFormat.write(value, to: file)
        source = try StructureSource(file: file)
        let document = DocumentContent(world: file, structure: source, persistence: DocumentPersistence.structure(source)).document
        editing = EditingSession(document: document, structure: source) { _ in }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    private static func entityFields(_ name: String, id: Int32, x: Double, y: Double) -> [String: NBT] {
        [
            "id": .string(name), "UUID": .ints([0, 0, 0, id]), "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
    }
}
