import Foundation
import WorldModel
import XCTest

@testable import Document

final class DocumentDigestTests: XCTestCase {
    func testHistoryCountMeaningIsStoredAndLegacyCommandsPrepareItOnceWhenDecoded() throws {
        let before = patch(0)
        let block = PagePatch(page: SectionPage(y: 0, palette: [.air], indices: [UInt16](repeating: 0, count: 4096)), removedObjects: [])
        let commands = [
            DocumentCommand(label: "Blocks", selection: BlockSelection(.zero, .zero), changedBlocks: 4096, pages: [change(0, after: block, before: before)]),
            DocumentCommand(
                label: "NBT", selection: BlockSelection(.zero, .zero), changedBlocks: 1,
                pages: [change(0, after: patch(0, metadata: .long(42)), before: before)]),
            DocumentCommand(
                label: "Mixed", selection: BlockSelection(.zero, .zero), changedBlocks: 4096, pages: [change(0, after: block, before: before)], entities: []),
        ]
        for (index, command) in commands.enumerated() {
            let expected = index == 0
            XCTAssertEqual(command.countsBlocks, expected)
            let data = try JSONEncoder().encode(command)
            let decoded = try JSONDecoder().decode(DocumentCommand.self, from: data)
            XCTAssertEqual(decoded.countsBlocks, expected)
            var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            legacy["countsBlocks"] = nil
            let restored = try JSONDecoder().decode(DocumentCommand.self, from: JSONSerialization.data(withJSONObject: legacy))
            for step in 0..<1000 {
                XCTAssertEqual(restored.historyEntry(index: step).countsBlocks, expected)
            }
        }
    }
    func testRepeatedStatusAndPresentationStayFreshAcrossBusyUndoAndClearHistory() async throws {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in DocumentSource(column: column, digest: Data([1])) }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        _ = try await document.fill(BlockSelection(.zero, .zero), with: stone, id: UUID())
        let before = await document.presentation()
        XCTAssertTrue(before.status.isDirty)
        for _ in 0..<1000 {
            let next = await document.presentation()
            XCTAssertEqual(next.history, before.history)
            XCTAssertEqual(next.status.isDirty, before.status.isDirty)
            XCTAssertEqual(next.status.editedPages, before.status.editedPages)
        }
        let id = UUID()
        try await document.begin(id)
        let busy = await document.status()
        XCTAssertTrue(busy.busy)
        XCTAssertEqual(busy.revision, before.status.revision)
        await document.finishOperation(id)
        _ = try await document.undo(id: UUID())
        let undone = await document.presentation()
        XCTAssertFalse(undone.status.isDirty)
        XCTAssertFalse(undone.status.busy)
        XCTAssertEqual(undone.history.cursor, 0)
        XCTAssertEqual(undone.status.editedPages, 0)
        _ = try await document.clearHistory(revision: undone.status.revision, id: UUID())
        let cleared = await document.presentation()
        XCTAssertTrue(cleared.history.entries.isEmpty)
        XCTAssertFalse(cleared.status.canRedo)
    }

    private let address = ColumnAddress(x: -1, z: 2)

    private func patch(_ y: Int, metadata: NBT? = nil) -> PagePatch {
        let state = BlockState(name: "example:stone", properties: ["variant": "blue"])
        let position = BlockPosition(x: -15, y: y * 16 + 1, z: 33)
        return PagePatch(
            page: SectionPage(y: y, palette: [state], indices: [UInt16](repeating: 0, count: 4096)), removedObjects: [],
            addedObjects: metadata.map { [BlockEntity(position: position, data: .compound(["id": .string("example:container"), "Custom": $0]))] })
    }

    private func change(_ y: Int, after: PagePatch, before: PagePatch? = nil) -> PageChange {
        PageChange(address: PageAddress(column: address, y: y), before: before, after: after)
    }

    func testDigestDoesNotDependOnSectionInsertionOrderOrGrouping() throws {
        let changes = [-4, 0, 20].map { change($0, after: patch($0)) }
        var together = DocumentView()
        var separate = DocumentView()
        try together.apply(changes, forward: true)
        for entry in changes.reversed() { try separate.apply([entry], forward: true) }
        XCTAssertEqual(together.stateDigest, separate.stateDigest)
        XCTAssertEqual(together.key(Data([1, 2, 3]), at: address), separate.key(Data([1, 2, 3]), at: address))
        XCTAssertEqual(together.column(ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)).sections.count, 3)
    }

    func testApplyUndoRedoRestoresDigestsAndInvalidatesOnlyAffectedNeighbors() throws {
        let first = change(-4, after: patch(-4, metadata: .long(42)))
        let second = change(20, after: patch(20))
        let input = Data([7])
        let far = ColumnAddress(x: 10, z: 10)
        var view = DocumentView()
        let empty = view.stateDigest
        try view.apply([first], forward: true)
        let before = view.stateDigest
        let key = view.key(input, at: address)
        let neighbor = view.key(input, at: address.neighbors[0])
        try view.apply([second], forward: true)
        let edited = view.stateDigest
        XCTAssertNotEqual(edited, before)
        XCTAssertNotEqual(view.key(input, at: address.neighbors[0]), neighbor)
        XCTAssertEqual(view.key(input, at: far), input)
        try view.apply([second], forward: false)
        XCTAssertEqual(view.stateDigest, before)
        XCTAssertEqual(view.key(input, at: address), key)
        try view.apply([second], forward: true)
        XCTAssertEqual(view.stateDigest, edited)
        try view.apply([second, first], forward: false)
        XCTAssertEqual(view.stateDigest, empty)
        XCTAssertNil(view.pages[address])
        XCTAssertNil(view.digests[address])
    }

    func testTypedForeignBlockDataAndPreviewMasksRemainPartOfFreshness() throws {
        var byte = DocumentView()
        var integer = DocumentView()
        var masked = DocumentView()
        let original = patch(0, metadata: .byte(7))
        try byte.apply([change(0, after: original)], forward: true)
        try integer.apply([change(0, after: patch(0, metadata: .int(7)))], forward: true)
        XCTAssertNotEqual(byte.stateDigest, integer.stateDigest)
        var preview = original
        preview.changedCells = Data(repeating: 1, count: 512)
        try masked.apply([change(0, after: preview)], forward: true)
        XCTAssertNotEqual(byte.stateDigest, masked.stateDigest)
        XCTAssertEqual(byte.pages[address]?[0]?.addedObjects?.first?.data["Custom"], .byte(7))
    }

    func testEveryPagePatchFieldRemainsPartOfFreshness() throws {
        func digest(_ value: PagePatch) throws -> Data {
            var view = DocumentView()
            try view.apply([change(0, after: value)], forward: true)
            return view.stateDigest
        }
        let original = patch(0)
        let page = original.page
        let position = BlockPosition(x: -15, y: 1, z: 33)
        let baseline = try digest(original)
        var variants = [
            PagePatch(page: SectionPage(y: -1, palette: page.palette, indices: page.indices), removedObjects: []),
            PagePatch(page: SectionPage(y: 0, palette: [.air], indices: page.indices), removedObjects: []),
            PagePatch(
                page: SectionPage(y: 0, palette: [.init(name: page.palette[0].name, properties: ["variant": "red"])], indices: page.indices), removedObjects: []
            ),
            PagePatch(page: page, removedObjects: [position]), PagePatch(page: page, removedObjects: [], addedObjects: []),
            PagePatch(page: page, removedObjects: [], changedCells: Data()),
            PagePatch(page: page, removedObjects: [], changedCells: Data(repeating: 1, count: 512)),
        ]
        for index in [0, 63, 64, 2047, 4095] {
            var values = Array(page.indices)
            values[index] = .max
            variants.append(PagePatch(page: SectionPage(y: 0, palette: page.palette, indices: values), removedObjects: []))
        }
        for value in variants { XCTAssertNotEqual(try digest(value), baseline) }
        XCTAssertEqual(Set(try variants.map(digest)).count, variants.count)
    }

    func testAllForeignNBTTypesAndDictionaryOrderKeepTheirDigestIdentity() throws {
        let variants: [NBT] = [
            .byte(7), .short(7), .int(7), .long(7), .float(7), .double(7),
            .float(Float(bitPattern: 0x7fc0_0001)), .float(Float(bitPattern: 0x7fc0_0002)),
            .double(Double(bitPattern: 0x7ff8_0000_0000_0001)), .double(Double(bitPattern: 0x7ff8_0000_0000_0002)),
            .bytes(Data([7])), .string("7"), .list(type: 1, []), .list(type: 4, []), .ints([7]), .longs([7]),
        ]
        var digests = Set<Data>()
        for metadata in variants {
            var view = DocumentView()
            try view.apply([change(0, after: patch(0, metadata: metadata))], forward: true)
            digests.insert(view.stateDigest)
        }
        XCTAssertEqual(digests.count, variants.count)
        let first = NBT.compound(["z": .long(42), "a": .list(type: 4, []), "foreign": .bytes(Data([0, 255]))])
        let second = NBT.compound(["foreign": .bytes(Data([0, 255])), "a": .list(type: 4, []), "z": .long(42)])
        var a = DocumentView()
        var b = DocumentView()
        try a.apply([change(0, after: patch(0, metadata: first))], forward: true)
        try b.apply([change(0, after: patch(0, metadata: second))], forward: true)
        XCTAssertEqual(a.stateDigest, b.stateDigest)
    }

    func testCodableRoundTripKeepsPageContentsMasksAndDigest() throws {
        var value = patch(-4, metadata: .compound(["Foreign": .longs([0, .max]), "Empty": .list(type: 4, [])]))
        value.changedCells = Data(repeating: 3, count: 512)
        let restored = try JSONDecoder().decode(PagePatch.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(restored, value)
        XCTAssertEqual(restored.changedCells, value.changedCells)
        XCTAssertEqual(Array(restored.page.indices), Array(value.page.indices))
        var original = DocumentView()
        var decoded = DocumentView()
        try original.apply([change(-4, after: value)], forward: true)
        try decoded.apply([change(-4, after: restored)], forward: true)
        XCTAssertEqual(original.stateDigest, decoded.stateDigest)
    }

    func testEntityRemovalAndTypedMetadataSurviveUndoAlongsideBlockPatches() throws {
        func command(_ field: NBT) throws -> DocumentCommand {
            let entities = try WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("example:creature"),
                            "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(-15), .double(1), .double(33)]), "Custom": field,
                        ])
                    ]))
            return DocumentCommand(
                label: "Edit entity", selection: BlockSelection(.zero, .zero), changedBlocks: 0, pages: [],
                entities: [EntityChange(column: address, before: nil, after: entities)])
        }
        var view = DocumentView()
        var typed = DocumentView()
        var cleared = DocumentView()
        let blocks = change(0, after: patch(0))
        try view.apply([blocks], forward: true)
        typed = view
        cleared = view
        let blockDigest = view.stateDigest
        let edit = try command(.byte(7))
        try view.apply(edit, forward: true)
        try typed.apply(command(.int(7)), forward: true)
        XCTAssertNotEqual(view.stateDigest, typed.stateDigest)
        let removal = DocumentCommand(
            label: "Remove entities", selection: BlockSelection(.zero, .zero), changedBlocks: 0, pages: [],
            entities: [EntityChange(column: address, before: nil, after: [])])
        try cleared.apply(removal, forward: true)
        XCTAssertNotEqual(cleared.stateDigest, blockDigest)
        let combined = view.stateDigest
        try view.apply([blocks], forward: false)
        XCTAssertNotNil(view.entityDigests[address])
        try view.apply([blocks], forward: true)
        XCTAssertEqual(view.stateDigest, combined)
        try view.apply(edit, forward: false)
        XCTAssertEqual(view.stateDigest, blockDigest)
        XCTAssertNil(view.entityDigests[address])
    }

    func testMixedBlockEntityAndQuarantineChangesRestoreEveryFreshnessComponent() throws {
        let entities = try WorldEntity.read(
            .list(
                type: 10,
                [
                    .compound([
                        "id": .string("example:creature"),
                        "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(-15), .double(1), .double(33)]), "Custom": .long(7),
                    ])
                ]))
        let record = QuarantinedRecord(
            column: address, folder: "entities", path: ["Entities"], index: 0,
            payload: Data([0, 255, 128]), reason: "Malformed foreign record", position: nil, dataVersion: 3955)
        let quarantine = QuarantinePatch(records: [record], retained: [record], blockEntities: [])
        let selection = BlockSelection(.zero, .zero)
        var retained = DocumentCommand(
            label: "Retain metadata", selection: selection, changedBlocks: 0, pages: [],
            entities: [EntityChange(column: address, before: nil, after: entities)])
        retained.quarantine = QuarantineChange(column: address, before: nil, after: quarantine)
        var view = DocumentView()
        try view.apply(retained, forward: true)
        let before = view.stateDigest
        let entityDigest = try XCTUnwrap(view.entityDigests[address])
        let quarantineDigest = try XCTUnwrap(view.quarantineDigests[address])
        let blocks = change(0, after: patch(0))
        try view.apply([blocks], forward: true)
        XCTAssertEqual(view.entityDigests[address], entityDigest)
        XCTAssertEqual(view.quarantineDigests[address], quarantineDigest)
        XCTAssertEqual(view.quarantine[address]?.records, [record])
        try view.apply([blocks], forward: false)
        XCTAssertEqual(view.stateDigest, before)
        var remove = DocumentCommand(
            label: "Remove metadata and fill", selection: selection, changedBlocks: 1, pages: [blocks],
            entities: [EntityChange(column: address, before: entities, after: [])])
        remove.quarantine = QuarantineChange(
            column: address, before: quarantine,
            after: QuarantinePatch(records: [], retained: [], blockEntities: []))
        try view.apply(remove, forward: true)
        let after = view.stateDigest
        XCTAssertNotEqual(view.entityDigests[address], entityDigest)
        XCTAssertNotEqual(view.quarantineDigests[address], quarantineDigest)
        XCTAssertEqual(view.entities[address], [])
        XCTAssertEqual(view.quarantine[address]?.records, [])
        try view.apply(remove, forward: false)
        XCTAssertEqual(view.stateDigest, before)
        XCTAssertEqual(view.entities[address], entities)
        XCTAssertEqual(view.entityDigests[address], entityDigest)
        XCTAssertEqual(view.quarantineDigests[address], quarantineDigest)
        try view.apply(remove, forward: true)
        XCTAssertEqual(view.stateDigest, after)
        try view.apply(remove, forward: false)
        try view.apply(retained, forward: false)
        XCTAssertEqual(view.stateDigest, DocumentView().stateDigest)
        XCTAssertNil(view.entityDigests[address])
        XCTAssertNil(view.quarantineDigests[address])
    }
}
