import XCTest
import Synchronization
import CryptoKit
@testable import Structura

final class DocumentPortTests: XCTestCase {
    private let point = BlockPosition(x: -1,y: -1,z: -1)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])

    private func source() -> DocumentSource {
        let page = SectionPage(y: -1,palette: [stone],indices: [UInt16](repeating: 0,count: 4096))
        return DocumentSource(column: ChunkColumn(address: point.column,dataVersion: 3955,sections: [-1:page],
            sourceBytes: 0,fingerprint: 0),digest: Data([1]))
    }

    func testApplyUndoRedoUseOnlyTheReaderAndMemoryHistory() async throws {
        let history = MemoryHistory(),source = source(),world = history.file
        let document = WorldDocument(world: world,draft: history) { address in address == source.column.address ? source : nil }
        try await document.restore()
        let selection = BlockSelection(point,point)
        _ = try await document.fill(selection,with: BlockState.air,id: UUID())
        let changed = try await document.column(point.column)
        XCTAssertEqual(changed?.sections[-1]?.state(15,15,15),BlockState.air)
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(point.column)
        XCTAssertEqual(undone?.sections[-1]?.state(15,15,15),stone)
        _ = try await document.redo(id: UUID())
        let reopened = WorldDocument(world: world,draft: history) { address in address == source.column.address ? source : nil }
        try await reopened.restore()
        let restored = try await reopened.column(point.column)
        XCTAssertEqual(restored?.sections[-1]?.state(15,15,15),BlockState.air)
        XCTAssertEqual(try history.read()?.archive.cursor,1)
    }

    func testHistoryFailureDoesNotAcceptTheEdit() async throws {
        let history = MemoryHistory(),source = source()
        let document = WorldDocument(world: history.file,draft: history) { _ in source }
        try await document.restore()
        history.rejectWrites()
        do {
            _ = try await document.fill(BlockSelection(point,point),with: BlockState.air,id: UUID())
            XCTFail("A failed history write accepted the edit")
        } catch {}
        let column = try await document.column(point.column),status = await document.status()
        XCTAssertEqual(column?.sections[-1]?.state(15,15,15),stone)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.busy)
        XCTAssertNil(try history.read())
    }

    func testAnotherDocumentCannotOverwriteAcceptedHistory() async throws {
        let history = MemoryHistory(),source = source()
        let first = WorldDocument(world: history.file,draft: history) { _ in source }
        let second = WorldDocument(world: history.file,draft: history) { _ in source }
        try await first.restore(); try await second.restore()
        _ = try await first.fill(BlockSelection(point,point),with: BlockState.air,id: UUID())
        do {
            _ = try await second.fill(BlockSelection(point,point),with: BlockState.air,id: UUID())
            XCTFail("A stale document replaced accepted history")
        } catch {}
        let status = await second.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try history.read()?.archive.commands.count,1)
    }
}

private final class MemoryHistory: HistoryStore {
    private struct State { var data: Data?; var rejects = false }
    let file = URL(fileURLWithPath: "/in-memory/"+UUID().uuidString)
    private let state = Mutex(State())

    func rejectWrites() { state.withLock { $0.rejects = true } }
    func read() throws -> DraftSnapshot? {
        try state.withLock { value in
            guard let data = value.data else { return nil }
            return DraftSnapshot(archive: try JSONDecoder().decode(DocumentArchive.self,from: data),digest: Data(SHA256.hash(data: data)))
        }
    }
    func encode(_ archive: DocumentArchive) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(archive)
    }
    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data {
        try write(encode(archive),replacing: expected)
    }
    func write(_ data: Data,replacing expected: Data?) throws -> Data {
        try state.withLock { value in
            guard !value.rejects else { throw WorldError.invalid("History write failed") }
            let digest = value.data.map { Data(SHA256.hash(data: $0)) }
            guard digest == expected else { throw WorldError.invalid("History changed") }
            value.data = data
            return Data(SHA256.hash(data: data))
        }
    }
    func preserve() throws -> String? { state.withLock { $0.data = nil }; return nil }
}
