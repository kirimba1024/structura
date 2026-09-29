import Foundation
import CryptoKit
import SQLite3

final class LegacyProjectReader {
    private var db: OpaquePointer?
    let revision: Int
    let metadata: [String: Any]

    init(_ file: URL,revision requested: Int? = nil,projectID: String? = nil) throws {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 8 << 30 else { throw WorldError.invalid("Legacy project exceeds 8 GiB") }
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else { sqlite3_close(db); db = nil; throw WorldError.invalid("Unable to read legacy project") }
        do {
            guard try Self.rows(db,"PRAGMA application_id").first?.first == "1398034481",
                  let version = try Self.rows(db,"PRAGMA user_version").first?.first,["1","2","3"].contains(version) else { throw WorldError.invalid("Unsupported legacy project schema") }
            _ = try Self.rows(db,"BEGIN")
            guard let header = try Self.rows(db,"SELECT id,revision FROM project").first,header.count == 2,
                  let latest = Int(header[1]),latest > 0,projectID == nil || projectID == header[0] else { throw WorldError.invalid("Invalid legacy project identity") }
            let revision = requested ?? latest
            guard revision > 0,revision <= latest,let digest = try Self.rows(db,"SELECT metadata_id FROM snapshots WHERE revision=\(revision)").first?.first else { throw WorldError.invalid("Legacy snapshot is missing") }
            self.revision = revision
            metadata = try Self.json(Self.object(db,digest))
        } catch { sqlite3_close(db); db = nil; throw error }
    }
    deinit { sqlite3_close(db) }

    func records(_ namespace: String) throws -> [([Any],Data)] {
        let namespace = namespace.replacingOccurrences(of: "'",with: "''")
        let rows = try Self.rows(db,"SELECT address,object_id FROM versions v WHERE namespace='\(namespace)' AND revision=(SELECT max(revision) FROM versions WHERE namespace=v.namespace AND address=v.address AND revision<=\(revision)) AND object_id IS NOT NULL ORDER BY address LIMIT 262145")
        guard rows.count <= 262144 else { throw WorldError.invalid("Legacy snapshot has too many records") }
        var bytes = 0
        return try rows.map { row in
            try Task.checkCancellation()
            guard row.count == 2,let address = try JSONSerialization.jsonObject(with: Data(row[0].utf8)) as? [Any] else { throw WorldError.invalid("Invalid project address") }
            let body = try Self.object(db,row[1]); bytes += body.count
            guard bytes <= 256 << 20 else { throw WorldError.invalid("Legacy namespace exceeds 256 MiB") }
            return (address,body)
        }
    }
    static func json(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw WorldError.invalid("Invalid project JSON") }; return object
    }
    private static func rows(_ db: OpaquePointer?,_ sql: String) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK else { throw WorldError.invalid("Legacy project query failed") }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW,result.count < 262146 else { throw WorldError.invalid("Invalid legacy project result") }
            result.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement,$0).map { String(cString: $0) } ?? "" })
        }
    }
    private static func object(_ db: OpaquePointer?,_ digest: String) throws -> Data {
        guard digest.count == 64,digest.allSatisfy(\.isHexDigit) else { throw WorldError.invalid("Invalid project digest") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db,"SELECT raw_size,CASE WHEN length(body)<=33619968 THEN body END FROM objects WHERE id='\(digest)'",-1,&statement,nil) == SQLITE_OK else { throw WorldError.invalid("Unable to read project object") }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw WorldError.invalid("Missing project object") }
        let size = sqlite3_column_int64(statement,0),count = Int(sqlite3_column_bytes(statement,1))
        guard (0...Int64(32 << 20)).contains(size),count > 0,let pointer = sqlite3_column_blob(statement,1) else { throw WorldError.invalid("Oversized project object") }
        let data = try Inflater.decode(Data(bytes: pointer,count: count),windowBits: 15,limit: 32 << 20)
        guard data.count == size,SHA256.hash(data: data).map({ String(format: "%02x",$0) }).joined() == digest else { throw WorldError.invalid("Legacy project checksum mismatch") }
        return data
    }
}

enum LegacyProjectImport {
    static func recover(_ file: URL,to output: URL,revision: Int? = nil,projectID: String? = nil) throws {
        guard !FileManager.default.fileExists(atPath: output.path) else { throw WorldError.invalid("Choose a new recovery file") }
        let reader = try LegacyProjectReader(file,revision: revision,projectID: projectID),record = reader.metadata
        guard record["schema"] as? Int == 1 else { throw WorldError.invalid("Unsupported project metadata") }
        let documents = try reader.records("document")
        guard let base = documents.first(where: { $0.0 as? [String] == ["base"] })?.1,
              case .compound(var root) = try StructureFormat.decode(base,text: false) else { throw WorldError.invalid("Legacy project base is missing") }
        var objects: [[Int]: NBT] = [:]
        for (_,body) in try reader.records("base/nbt") {
            guard let rows = try JSONSerialization.jsonObject(with: body) as? [[Any]] else { throw WorldError.invalid("Invalid project block NBT") }
            for row in rows {
                guard row.count == 2,let point = row[0] as? [Int],point.count == 3,let text = row[1] as? String else { throw WorldError.invalid("Invalid project block NBT record") }
                objects[point] = try SNBT.decode(text)
            }
        }
        var records: [[Int]: NBT] = [:]
        for (_,body) in try reader.records("base/records") {
            guard let rows = try JSONSerialization.jsonObject(with: body) as? [[Any]] else { throw WorldError.invalid("Invalid project block records") }
            for row in rows {
                guard row.count == 2,let point = row[0] as? [Int],point.count == 3,let text = row[1] as? String else { throw WorldError.invalid("Invalid project block record") }
                records[point] = try SNBT.decode(text)
            }
        }
        var blocks: [NBT] = []
        for (address,body) in try reader.records("base/blocks") {
            guard let address = address as? [Int],address.count == 3,address.allSatisfy({ (-1_875_000...1_875_000).contains($0) }) else { throw WorldError.invalid("Invalid project section address") }
            for (i,state) in try LegacySection.decode(body).enumerated() where state >= 0 {
                let point = LegacySection.point(i,address: address)
                guard point.allSatisfy({ abs($0) <= 30_000_000 }) else { throw WorldError.invalid("Invalid project block coordinate") }
                var fields: [String: NBT] = [:]
                if case .compound(let record)? = records[point] { fields = record }
                fields["pos"] = .list(type: 3,point.map { .int(Int32($0)) }); fields["state"] = .int(Int32(state))
                fields["nbt"] = objects[point]; blocks.append(.compound(fields))
                guard blocks.count <= 4_194_304 else { throw WorldError.invalid("Project recovery exceeds the structure cell limit") }
            }
        }
        root["blocks"] = .list(type: 10,blocks)
        var cells: [[Any]] = []
        for (address,body) in try reader.records("cells") {
            guard let address = address as? [Int],address.count == 3,address.allSatisfy({ (-1_875_000...1_875_000).contains($0) }) else { throw WorldError.invalid("Invalid project cell address") }
            let page = try LegacyProjectReader.json(body)
            guard let palette = page["palette"] as? [Any],let encoded = page["indices"] as? String,let bytes = Data(base64Encoded: encoded) else { throw WorldError.invalid("Invalid project cell page") }
            for (i,index) in try LegacySection.decode(bytes).enumerated() where index >= 0 {
                guard palette.indices.contains(index) else { throw WorldError.invalid("Invalid project cell palette index") }
                let point = LegacySection.point(i,address: address)
                var value = palette[index]
                if var cell = value as? [String: Any],let origin = cell["origin"] as? [Int],origin.count == 3 {
                    cell["origin"] = zip(origin,point).map(+); value = cell
                }
                cells.append([point,value])
                guard cells.count <= 4_194_304 else { throw WorldError.invalid("Project cell overlay exceeds the recovery limit") }
            }
        }
        guard let entityBytes = documents.first(where: { $0.0 as? [String] == ["entities"] })?.1 else { throw WorldError.invalid("Legacy project entity record is missing") }
        let entities = try LegacyProjectReader.json(entityBytes)
        var recovered = try LegacyDraftImport.recovered(.compound(root),record: record,patch: ["cells":cells,"entities":entities["entities"] ?? [:]])
        if case .compound(var fields) = recovered {
            fields["StructuraLegacyProject"] = .string(file.path)
            fields["StructuraLegacyRevision"] = .long(Int64(reader.revision))
            do {
                if let archive = try LegacyHistoryImport.archive(reader,current: recovered,base: .compound(root),entities: entities["entities"] as? [String: Any] ?? [:]) {
                    let data = try JSONEncoder().encode(archive)
                    guard data.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("Recovered Undo history exceeds 32 MiB") }
                    fields["StructuraImportedHistory"] = .bytes(data)
                    fields["StructuraRecoveryNotice"] = .string("Recovered the project view and Undo/Redo history. The original project remains unchanged.")
                }
            } catch {
                fields["StructuraRecoveryNotice"] = .string("Recovered the project view. History remains in the original project: "+error.localizedDescription)
            }
            recovered = .compound(fields)
        }
        try StructureFormat.writeRoot(recovered,to: output)
    }
}
