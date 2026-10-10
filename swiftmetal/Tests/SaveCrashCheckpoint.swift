import XCTest
import Darwin
@testable import Structura

struct SaveCrashCheckpoint: Sendable {
    let directory: URL
    let phase: String

    func stop(_ current: String) throws {
        guard phase == current else { return }
        let marker = try JSONSerialization.data(withJSONObject: ["pid":getpid(),"phase":current,"signal":"SIGKILL"])
        try DurableFile.write(marker,to: directory.appendingPathComponent("ready.json"))
        guard kill(getpid(),SIGKILL) == 0 else { throw WorldError.invalid("Unable to interrupt the test writer") }
    }
}

struct SaveCrashHistory: HistoryStore {
    let history: JournalHistory
    let checkpoint: SaveCrashCheckpoint
    var file: URL { history.file }
    func read() throws -> DraftSnapshot? { try history.read() }
    func encode(_ archive: DocumentArchive) throws -> Data { try history.encode(archive) }
    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data {
        try history.write(archive,replacing: expected)
    }
    func write(_ data: Data,replacing expected: Data?) throws -> Data {
        try checkpoint.stop("checkpoint")
        return try history.write(data,replacing: expected)
    }
    func preserve() throws -> String? { try history.preserve() }
}

struct SaveCrashWorld: Sendable {
    let directory: URL
    var world: URL { directory.appendingPathComponent("world") }
    var history: JournalHistory { JournalHistory(world: world,directory: directory.appendingPathComponent("history/nested")) }
    let points = [BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 513,y: 1,z: 1)]
    let stone = BlockState(name: "minecraft:stone",properties: [:])
    let glass = BlockState(name: "minecraft:glass",properties: [:])
    let custom: NBT = .compound(["long":.long(9_007_199_254_740_993),"bytes":.bytes(Data([0,127,255]))])

    func prepare() throws {
        let temporary = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.moveItem(at: temporary,to: world)
        try DurableFile.write(Deflater.encode(NBTWriter.encode(.compound(["Data":.compound(["DataVersion":.int(3955)])])),gzip: true),
                              to: world.appendingPathComponent("level.dat"))
        let reader = AnvilReader(world: world)
        let source = try XCTUnwrap(reader.source(points[0].column))
        var nbt = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var fields) = try nbt.read() else { throw WorldError.invalid("Invalid test column") }
        fields["mod:custom"] = custom
        var second = fields; second["xPos"] = .int(32)
        try AnvilWriter.write([points[0].column:NBTWriter.encode(.compound(fields)),points[1].column:NBTWriter.encode(.compound(second))],
                              to: world.appendingPathComponent("region"))
        let entity: NBT = .compound(["id":.string("minecraft:pig"),"UUID":.ints([1,2,3,4]),
            "Pos":.list(type: 6,[.double(1.25),.double(1),.double(1.75)]),"mod:custom":custom])
        let entities: NBT = .compound(["DataVersion":.int(3955),"Position":.ints([0,0]),
            "Entities":.list(type: 10,[entity]),"mod:custom":custom])
        let poi: NBT = .compound(["Sections":.compound(["0":.compound(["Valid":.byte(1),"Records":.list(type: 10,[])])]),"mod:custom":custom])
        try AnvilWriter.write([points[0].column:NBTWriter.encode(entities)],to: world.appendingPathComponent("entities"))
        try AnvilWriter.write([points[0].column:NBTWriter.encode(poi)],to: world.appendingPathComponent("poi"))
        let paths = ["level.dat","region/r.0.0.mca","region/r.1.0.mca","entities/r.0.0.mca","poi/r.0.0.mca"]
        let originals = try Dictionary(uniqueKeysWithValues: paths.map { ($0,try Data(contentsOf: world.appendingPathComponent($0))) })
        try DurableFile.write(JSONEncoder().encode(originals),to: directory.appendingPathComponent("originals.json"))
    }

    func document(draft: any HistoryStore) async throws -> WorldDocument {
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world,draft: draft,persistence: backing) { try backing.source($0) }
        try await document.restore()
        return document
    }

    func edit(_ document: WorldDocument) async throws {
        var edits = points.map { RegionEdit(selection: BlockSelection($0,$0),state: glass) }
        edits[0].removeEntities = true
        _ = try await document.edit(edits,label: "Glass and pig",id: UUID())
    }

    func verify(committed: Bool) async throws {
        let draft = history
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        let reader = AnvilReader(world: world)
        let originals = try JSONDecoder().decode([String:Data].self,from: Data(contentsOf: directory.appendingPathComponent("originals.json")))
        if !committed {
            for (path,bytes) in originals { XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),bytes,path) }
        }
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("level.dat")),originals["level.dat"])
        for point in points {
            XCTAssertEqual(try reader.read(point.column)?.sections[0]?.state(1,1,1),committed ? glass : stone)
            var nbt = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(point.column))))
            XCTAssertEqual(try nbt.read()["mod:custom"],custom)
        }
        for folder in ["entities","poi"] {
            var nbt = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(points[0].column,folder: folder))))
            let root = try nbt.read()
            XCTAssertEqual(root["mod:custom"],custom)
            if folder == "poi" { XCTAssertEqual(root["Sections"]?["0"]?["Valid"],.byte(committed ? 0 : 1)) }
        }
        let document = try await document(draft: draft),status = await document.status()
        XCTAssertEqual(status.isDirty,!committed); XCTAssertTrue(status.canUndo)
        for point in points {
            let column = try await document.column(point.column)
            XCTAssertEqual(column?.sections[0]?.state(1,1,1),glass)
        }
        let entities = try await document.column(points[0].column)?.entities
        XCTAssertEqual(entities?.count,0)
        _ = try await document.undo(id: UUID())
        for point in points {
            let column = try await document.column(point.column)
            XCTAssertEqual(column?.sections[0]?.state(1,1,1),stone)
        }
        let undone = try await document.column(points[0].column)
        XCTAssertEqual(undone?.entities.count,1)
        _ = try await document.redo(id: UUID()); _ = try await document.save()
        let reopened = try await self.document(draft: history),saved = await reopened.status()
        XCTAssertFalse(saved.isDirty); XCTAssertTrue(saved.canUndo)
        XCTAssertEqual(try reader.read(points[1].column)?.sections[0]?.state(1,1,1),glass)
        let lease = try SaveLease(document: world,isWorld: true); lease.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
    }
}
