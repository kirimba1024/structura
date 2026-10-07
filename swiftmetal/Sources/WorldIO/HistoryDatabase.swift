import Foundation
import SQLite3

final class HistoryDatabase {
    private var database: OpaquePointer?

    init(file: URL,writing: Bool) throws {
        let existed = FileManager.default.fileExists(atPath: file.path)
        let recovering = FileManager.default.fileExists(atPath: file.path+"-journal")
        let flags = writing ? SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE : recovering ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(file.path,&database,flags|SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else {
            sqlite3_close(database); database = nil
            throw WorldError.invalid("Unable to open undo history")
        }
        sqlite3_busy_timeout(database,1000)
        do {
            try execute("PRAGMA fullfsync=ON")
            let version = try integer("PRAGMA user_version")
            guard version == 1 || writing && !existed else { throw WorldError.invalid("Unsupported undo history database") }
            if writing {
                try execute("PRAGMA journal_mode=DELETE; PRAGMA synchronous=EXTRA")
                if !existed {
                    try execute("PRAGMA auto_vacuum=FULL")
                    try execute("BEGIN IMMEDIATE; CREATE TABLE head (slot INTEGER PRIMARY KEY CHECK(slot=1),payload BLOB NOT NULL,digest BLOB NOT NULL); CREATE TABLE commands (position INTEGER PRIMARY KEY,payload BLOB NOT NULL); CREATE TABLE baselines (x INTEGER NOT NULL,z INTEGER NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(x,z)); PRAGMA user_version=1; COMMIT")
                }
            }
        } catch {
            sqlite3_close(database); database = nil
            throw error
        }
    }

    deinit { sqlite3_close(database) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(database,sql,nil,nil,nil) == SQLITE_OK else { throw failure() }
    }

    func put(_ sql: String,_ values: [Data]) throws {
        let query = try prepare(sql)
        defer { sqlite3_finalize(query) }
        let transient = unsafeBitCast(-1,to: sqlite3_destructor_type.self)
        for (index,data) in values.enumerated() {
            let result = data.withUnsafeBytes { sqlite3_bind_blob(query,Int32(index+1),$0.baseAddress,Int32($0.count),transient) }
            guard result == SQLITE_OK else { throw failure() }
        }
        guard sqlite3_step(query) == SQLITE_DONE else { throw failure() }
    }

    func blobs(_ sql: String,columns: Int = 1) throws -> [[Data]] {
        let query = try prepare(sql)
        defer { sqlite3_finalize(query) }
        var rows: [[Data]] = []
        while true {
            let result = sqlite3_step(query)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else { throw failure() }
            rows.append(try (0..<columns).map { column in
                let count = Int(sqlite3_column_bytes(query,Int32(column)))
                guard count <= HistoryLimits.bytes else { throw WorldError.invalid("Undo history contains an oversized record") }
                guard count > 0,let bytes = sqlite3_column_blob(query,Int32(column)) else { return Data() }
                return Data(bytes: bytes,count: count)
            })
        }
    }

    func integer(_ sql: String) throws -> Int {
        let query = try prepare(sql)
        defer { sqlite3_finalize(query) }
        guard sqlite3_step(query) == SQLITE_ROW else { throw failure() }
        return Int(sqlite3_column_int64(query,0))
    }

    func validateSize() throws {
        let count = try integer("SELECT COUNT(*) FROM commands")
        let bytes = try integer("SELECT COALESCE((SELECT SUM(length(payload)) FROM commands),0)+COALESCE((SELECT SUM(length(payload)) FROM baselines),0)+COALESCE((SELECT length(payload) FROM head WHERE slot=1),0)")
        guard count <= 4096,bytes <= HistoryLimits.bytes else { throw WorldError.invalid("Undo history is full. This action was not applied") }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(database,sql,-1,&query,nil) == SQLITE_OK,let query else {
            sqlite3_finalize(query)
            throw failure()
        }
        return query
    }

    private func failure() -> WorldError {
        .invalid("Unable to update undo history: "+String(cString: sqlite3_errmsg(database)))
    }
}
