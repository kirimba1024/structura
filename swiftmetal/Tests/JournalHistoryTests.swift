import XCTest
import SQLite3
import Darwin
@testable import Structura

final class JournalHistoryTests: XCTestCase {
    func testCompressedBaselinesSaveBeyondTheOldJSONLimitAndReadMixedLegacyRows() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path)
        archive.append(command(0))
        archive.baselines = Dictionary(uniqueKeysWithValues: (0..<20).map { x in
            let address = ColumnAddress(x: x,z: 0)
            let sections = Dictionary(uniqueKeysWithValues: (-128..<128).map { y in
                (y,SectionPage(y: y,palette: [.air],indices: [UInt16](repeating: 0,count: 4096)))
            })
            return (address,ChunkColumn(address: address,dataVersion: 3955,sections: sections,sourceBytes: 0,fingerprint: 0))
        })
        let raw = try JSONEncoder().encode(archive)
        XCTAssertGreaterThan(raw.count,HistoryLimits.bytes)
        let token = try journal.write(archive,replacing: nil)
        let database = try HistoryDatabase(file: journal.file,writing: true)
        try database.put("UPDATE commands SET payload=? WHERE position=0",[try JSONEncoder().encode(archive.commands[0])])
        let restored = try XCTUnwrap(JournalHistory(file: journal.file).read())
        XCTAssertEqual(restored.digest,token)
        XCTAssertEqual(restored.archive.commands.first?.label,archive.commands.first?.label)
        XCTAssertEqual(restored.archive.baselines,archive.baselines)
        XCTAssertLessThan(try database.integer("SELECT SUM(length(payload)) FROM baselines"),1 << 20)
    }

    func testLegacyDraftMigratesWithUndoAndSurvivesSaveAndReopen() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let directory = world.appendingPathComponent("history"),legacy = DocumentDraft(world: world,directory: directory)
        let store = WorldStore(world: world)
        let original = WorldDocument(world: world,draft: legacy,persistence: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        try await original.restore()
        let point = BlockPosition(x: 2,y: 1,z: 3),selection = BlockSelection(point,point)
        let state = BlockState(name: "minecraft:diamond_block",properties: [:])
        _ = try await original.edit([RegionEdit(selection: selection,state: state)],label: "Diamond",id: UUID())
        let journal = JournalHistory(world: world,directory: directory)
        let document = WorldDocument(world: world,draft: journal,persistence: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        try await document.restore()
        _ = try await document.edit([RegionEdit(selection: selection,state: .air)],label: "Remove",id: UUID())
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.file.path))
        XCTAssertTrue(PreservedDrafts.list(for: journal).isEmpty)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        let reopenedStore = WorldStore(world: world)
        let reopened = WorldDocument(world: world,draft: JournalHistory(world: world,directory: directory),persistence: DocumentPersistence.world(world)) { try await reopenedStore.documentSource($0) }
        try await reopened.restore()
        let history = await reopened.history()
        XCTAssertEqual(history.entries.count,2)
        XCTAssertEqual(history.cursor,1)
        _ = try await reopened.undo(id: UUID())
        _ = try await reopened.save()
        XCTAssertNotEqual(try AnvilReader(world: world).read(point.column)?.sections[point.section]?.state(2,1,3),state)
        _ = try await reopened.redo(id: UUID())
        _ = try await reopened.save()
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[point.section]?.state(2,1,3),state)
        let backups = WorldBackups.list(document: world,isWorld: true,draft: journal)
        XCTAssertFalse(backups.isEmpty)
        XCTAssertTrue(backups.allSatisfy { $0.draft.file.pathExtension == "sqlite" })
    }

    func testStaleWriterCannotChangeCommittedHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = JournalHistory(world: directory,directory: directory),second = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path)
        archive.append(command(0))
        let token = try first.write(archive,replacing: nil)
        _ = try second.read()
        archive.append(command(1))
        let next = try first.write(archive,replacing: token)
        XCTAssertThrowsError(try second.write(archive,replacing: token))
        XCTAssertEqual(try second.read()?.digest,next)
        XCTAssertEqual(try second.read()?.archive.commands.count,2)
    }

    func testFailedInsertRollsBackHeadAndCommands() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path)
        archive.append(command(0))
        let token = try journal.write(archive,replacing: nil)
        try sql(journal.file,"CREATE TRIGGER reject_insert BEFORE INSERT ON commands BEGIN SELECT RAISE(ABORT,'simulated storage failure'); END")
        archive.append(command(1))
        XCTAssertThrowsError(try journal.write(archive,replacing: token))
        let reopened = try XCTUnwrap(JournalHistory(file: journal.file).read())
        XCTAssertEqual(reopened.digest,token)
        XCTAssertEqual(reopened.archive.commands.count,1)
        XCTAssertEqual(reopened.archive.cursor,1)
    }

    func testKilledWriterRestoresAnUncommittedTransaction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path)
        for index in 0..<40 { archive.append(command(index)) }
        let token = try journal.write(archive,replacing: nil)
        let process = Process(),input = Pipe(),output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [journal.file.path]
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { kill(process.processIdentifier,SIGKILL); process.waitUntilExit() } }
        try input.fileHandleForWriting.write(contentsOf: Data("PRAGMA cache_size=1; BEGIN IMMEDIATE; UPDATE commands SET payload=zeroblob(8192);\n.print prepared\n".utf8))
        let prepared = try output.fileHandleForReading.read(upToCount: 9)
        XCTAssertEqual(prepared,Data("prepared\n".utf8))
        kill(process.processIdentifier,SIGKILL); process.waitUntilExit()
        let reopened = try XCTUnwrap(JournalHistory(file: journal.file).read())
        XCTAssertEqual(reopened.digest,token)
        XCTAssertEqual(reopened.archive.commands.count,40)
        XCTAssertEqual(reopened.archive.commands.first?.label,"Edit 0")
        XCTAssertEqual(reopened.archive.commands.last?.label,"Edit 39")
    }

    func testAppendWritesOnlyTheNewCommandAtOneHundredAndOneThousandActions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path),token: Data?
        var samples: [[String: Any]] = []
        for index in 0..<1001 {
            archive.append(command(index))
            let start = ProcessInfo.processInfo.systemUptime
            let data = try journal.encode(archive)
            token = try journal.write(data,replacing: token)
            if [0,99,999].contains(index) {
                samples.append(["actions":index+1,"bytes_written":data.count,"append_ms":(ProcessInfo.processInfo.systemUptime-start)*1000])
                XCTAssertLessThan(data.count,16 << 10)
            }
        }
        XCTAssertEqual(try JournalHistory(file: journal.file).read()?.archive.commands.count,1001)
        let report = try JSONSerialization.data(withJSONObject: samples,options: [.prettyPrinted,.sortedKeys])
        #if DEBUG
        let configuration = "Debug"
        #else
        let configuration = "Release"
        #endif
        let file = URL(fileURLWithPath: "/tmp/structura-history-\(configuration).json")
        try report.write(to: file)
        print("HISTORY_APPEND_REPORT \(file.path)")
    }

    func testPreservedSQLiteHistoryCanBeLoadedWithoutChangingTheWorld() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = JournalHistory(world: directory,directory: directory)
        var archive = DocumentArchive(world: directory.path)
        archive.append(command(0))
        _ = try journal.write(archive,replacing: nil)
        let name = try XCTUnwrap(journal.preserve())
        XCTAssertNil(try journal.read())
        let file = directory.appendingPathComponent("Preserved").appendingPathComponent(name)
        let preserved = try XCTUnwrap(JournalHistory(file: file).read())
        XCTAssertEqual(preserved.archive.commands.count,1)
        XCTAssertEqual(preserved.archive.commands.first?.label,"Edit 0")
    }

    func testDurableAppendSamplesAtDifferentHistoryLengths() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_HISTORY_MEASURE"] == "1" else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var reports: [[String: Any]] = []
        for count in [1,100,1000] {
            let file = directory.appendingPathComponent("history-\(count).sqlite")
            let journal = JournalHistory(file: file)
            var archive = DocumentArchive(world: directory.path)
            for index in 0..<count { archive.append(command(index)) }
            var token = try journal.write(archive,replacing: nil)
            var milliseconds: [Double] = [],sizes: [Int] = []
            for index in 0..<20 {
                archive.append(command(count+index))
                let start = ProcessInfo.processInfo.systemUptime
                let data = try journal.encode(archive)
                token = try journal.write(data,replacing: token)
                milliseconds.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                sizes.append(data.count)
                archive.commands.removeLast()
                archive.cursor = archive.commands.count
                token = try journal.write(archive,replacing: token)
            }
            XCTAssertEqual(try JournalHistory(file: file).read()?.archive.commands.count,count)
            reports.append(["history_actions":count,"append_ms":milliseconds,"update_bytes":sizes])
        }
        let report = try JSONSerialization.data(withJSONObject: reports,options: [.prettyPrinted,.sortedKeys])
        let file = URL(fileURLWithPath: "/tmp/structura-history-durable.json")
        try report.write(to: file)
        print("HISTORY_DURABLE_REPORT \(file.path)")
    }

    private func command(_ index: Int) -> DocumentCommand {
        let point = BlockPosition(x: 2,y: 1,z: 3)
        let page = SectionPage(y: 0,palette: [.air],indices: [UInt16](repeating: 0,count: 4096))
        return DocumentCommand(label: "Edit \(index)",selection: BlockSelection(point,point),changedBlocks: 1,
            pages: [PageChange(address: PageAddress(column: point.column,y: 0),before: nil,
                after: PagePatch(page: page,removedObjects: []))])
    }

    private func sql(_ file: URL,_ statement: String) throws {
        var database: OpaquePointer?
        guard sqlite3_open(file.path,&database) == SQLITE_OK else { throw WorldError.invalid("Test history is unavailable") }
        defer { sqlite3_close(database) }
        guard sqlite3_exec(database,statement,nil,nil,nil) == SQLITE_OK else { throw WorldError.invalid("Test history setup failed") }
    }
}
