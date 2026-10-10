import XCTest
@testable import Structura

final class SaveCrashTests: XCTestCase {
    private struct Context: Decodable {
        let scenario: String
        let phase: String
    }
    private struct PlayerFixture: Codable {
        let path: String
        let original: Data
        let expected: NBT
    }

    private func context() throws -> (URL,Context) {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_SAVE_CRASH_CASE"] else {
            throw XCTSkip("Run Tools/save-crash.py for disposable process interruption scenarios")
        }
        let directory = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard directory.path.hasPrefix(temporary.path+"/") || directory.path.hasPrefix("/private/tmp/") else {
            throw WorldError.invalid("Save crash cases require a disposable temporary directory")
        }
        let context = try JSONDecoder().decode(Context.self,from: Data(contentsOf: directory.appendingPathComponent("case.json")))
        return (directory,context)
    }

    func testInterruptedWriter() async throws {
        let (directory,context) = try context()
        let checkpoint = SaveCrashCheckpoint(directory: directory,phase: context.phase)
        switch context.scenario {
        case "world": try await writeWorld(directory,checkpoint: checkpoint)
        case "player-local","player-profile": try writePlayer(directory,nested: context.scenario == "player-local",checkpoint: checkpoint)
        case "history","migration": try await writeHistory(directory,migration: context.scenario == "migration",checkpoint: checkpoint)
        default: throw WorldError.invalid("Unknown save crash scenario")
        }
        XCTFail("The selected interruption checkpoint was not reached")
    }

    func testFreshProcessRecovery() async throws {
        let (directory,context) = try context()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ready.json").path))
        switch context.scenario {
        case "world":
            try await SaveCrashWorld(directory: directory).verify(committed: ["committed","finished"].contains(context.phase))
        case "player-local","player-profile": try verifyPlayer(directory,committed: context.phase == "finished")
        case "history","migration": try await verifyHistory(directory,migration: context.scenario == "migration",committed: context.phase == "committed")
        default: throw WorldError.invalid("Unknown save crash scenario")
        }
    }

    private func writeWorld(_ directory: URL,checkpoint: SaveCrashCheckpoint) async throws {
        let scenario = SaveCrashWorld(directory: directory)
        try scenario.prepare()
        let draft = SaveCrashHistory(history: scenario.history,checkpoint: checkpoint)
        let document = try await scenario.document(draft: draft)
        try await scenario.edit(document)
        if checkpoint.phase == "partial" {
            let state = try await document.exportState()
            let prepared = try DocumentPersistence.world(scenario.world).prepare(view: state.view,sources: state.sources,draft: draft)
            let transaction = try XCTUnwrap(prepared as? FileTransaction)
            XCTAssertGreaterThan(transaction.journal.entries.count,1)
            try transaction.install { index in if index == 0 { try checkpoint.stop("partial") } }
        } else {
            _ = try await document.save { progress in
                let phase = ["Writing changed files":"prepared","Recording saved changes":"installed","Finishing backup":"committed"][progress.title]
                if let phase {
                    do { try checkpoint.stop(phase) }
                    catch { XCTFail(error.localizedDescription) }
                }
            }
            try checkpoint.stop("finished")
        }
    }

    private func writePlayer(_ directory: URL,nested: Bool,checkpoint: SaveCrashCheckpoint) throws {
        let source = try PlayerSaveScenario(nested: nested)
        defer { source.remove() }
        let world = directory.appendingPathComponent("world")
        try FileManager.default.copyItem(at: source.world,to: world)
        let path = String(source.file.path.dropFirst(source.world.path.count+1))
        let fixture = PlayerFixture(path: path,original: source.original,expected: source.expectedRoot)
        try DurableFile.write(JSONEncoder().encode(fixture),to: directory.appendingPathComponent("player.json"))
        let player = try XCTUnwrap(PlayerStorage.list(world).first)
        let draft = JournalHistory(world: world,directory: directory.appendingPathComponent("history/nested"))
        if checkpoint.phase == "finished" {
            try PlayerStorage.save(player,source.updated,draft: draft)
            try checkpoint.stop("finished")
        } else {
            var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: [path],lease: SaveLease(document: world,isWorld: true))
            try DurableFile.write(Deflater.encode(NBTWriter.encode(fixture.expected),gzip: true),to: transaction.staging.appendingPathComponent(path))
            try transaction.seal(); try checkpoint.stop("prepared")
            try transaction.install(); try checkpoint.stop("installed")
        }
    }

    private func verifyPlayer(_ directory: URL,committed: Bool) throws {
        let fixture = try JSONDecoder().decode(PlayerFixture.self,from: Data(contentsOf: directory.appendingPathComponent("player.json")))
        let world = directory.appendingPathComponent("world"),file = world.appendingPathComponent(fixture.path)
        let draft = JournalHistory(world: world,directory: directory.appendingPathComponent("history/nested"))
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        if !committed {
            XCTAssertEqual(try Data(contentsOf: file),fixture.original)
            let player = try XCTUnwrap(PlayerStorage.list(world).first)
            let updated = player.nested ? try XCTUnwrap(fixture.expected["Data"]?["Player"]) : fixture.expected
            try PlayerStorage.save(player,updated,draft: draft)
        }
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        XCTAssertEqual(try reader.read(),fixture.expected)
        let backups = draft.file.deletingLastPathComponent().appendingPathComponent("Backups")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: backups,includingPropertiesForKeys: nil))
        var originals = 0
        for case let candidate as URL in files where candidate.path.contains("/old/") && candidate.lastPathComponent == file.lastPathComponent {
            XCTAssertEqual(try Data(contentsOf: candidate),fixture.original)
            originals += 1
        }
        XCTAssertEqual(originals,1)
        let lease = try SaveLease(document: world,isWorld: true); lease.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
    }

    private func writeHistory(_ directory: URL,migration: Bool,checkpoint: SaveCrashCheckpoint) async throws {
        let scenario = SaveCrashWorld(directory: directory)
        try scenario.prepare()
        let legacy = DocumentDraft(world: scenario.world,directory: directory.appendingPathComponent("history/nested"))
        let history = scenario.history
        let draft: any HistoryStore = migration ? legacy : history
        let document = try await scenario.document(draft: draft)
        try await scenario.edit(document)
        let snapshot = try XCTUnwrap(draft.read())
        try DurableFile.write(JSONEncoder().encode(snapshot.archive),to: directory.appendingPathComponent("archive.json"))
        if migration { try DurableFile.write(Data(contentsOf: legacy.file),to: directory.appendingPathComponent("legacy.json")) }
        if checkpoint.phase == "uncommitted" {
            let database = try HistoryDatabase(file: history.file,writing: true)
            try database.execute("PRAGMA cache_size=1; BEGIN IMMEDIATE")
            if migration {
                try database.put("INSERT INTO head(slot,payload,digest) VALUES(1,?,?)",[Data(repeating: 1,count: 32768),Data(repeating: 2,count: 32)])
            } else {
                try database.execute("UPDATE commands SET payload=zeroblob(32768); UPDATE head SET payload=zeroblob(32768)")
            }
            try checkpoint.stop("uncommitted")
        } else {
            var archive = snapshot.archive
            archive.selection = BlockSelection(scenario.points[1],scenario.points[1])
            _ = try history.write(archive,replacing: snapshot.digest)
            try checkpoint.stop("committed")
        }
    }

    private func verifyHistory(_ directory: URL,migration: Bool,committed: Bool) async throws {
        let scenario = SaveCrashWorld(directory: directory),history = scenario.history
        let original = try JSONDecoder().decode(DocumentArchive.self,from: Data(contentsOf: directory.appendingPathComponent("archive.json")))
        let snapshot = try XCTUnwrap(history.read())
        XCTAssertEqual(snapshot.archive.cursor,original.cursor)
        XCTAssertEqual(snapshot.archive.commands.map(\.identifier),original.commands.map(\.identifier))
        XCTAssertEqual(snapshot.archive.selection,committed ? BlockSelection(scenario.points[1],scenario.points[1]) : original.selection)
        if migration {
            let legacy = DocumentDraft(world: scenario.world,directory: directory.appendingPathComponent("history/nested"))
            let bytes = try Data(contentsOf: directory.appendingPathComponent("legacy.json"))
            if !committed { XCTAssertEqual(try Data(contentsOf: legacy.file),bytes) }
            else {
                let preserved = try FileManager.default.contentsOfDirectory(at: legacy.file.deletingLastPathComponent().appendingPathComponent("Preserved"),includingPropertiesForKeys: nil)
                XCTAssertTrue(try preserved.contains { try Data(contentsOf: $0) == bytes })
            }
        }
        let document = try await scenario.document(draft: history)
        _ = try await document.undo(id: UUID()); _ = try await document.redo(id: UUID())
        _ = try await document.save()
        let reopened = try await scenario.document(draft: scenario.history),status = await reopened.status()
        XCTAssertFalse(status.isDirty); XCTAssertTrue(status.canUndo)
        XCTAssertEqual(try AnvilReader(world: scenario.world).read(scenario.points[1].column)?.sections[0]?.state(1,1,1),scenario.glass)
    }
}
