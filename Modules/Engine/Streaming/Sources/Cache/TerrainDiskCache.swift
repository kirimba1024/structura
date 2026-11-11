import FileIO
import Foundation
import Meshing
import SQLite3
import Synchronization
import WorldModel

package final class TerrainDiskCache: Sendable {
    private struct Connection {
        var database: OpaquePointer?
        var pendingUses: [Data: Int64] = [:]
    }
    private let connection = Mutex(Connection())
    private let directory: URL
    private let pageLimit: Int
    private let payloadLimit: Int

    package init(directory: URL, byteLimit: Int, retainingEntries: Bool = false) {
        self.directory = directory
        let pageBytes = 4096
        pageLimit = retainingEntries ? 536_870_911 : max(16, byteLimit / 2 / pageBytes)
        payloadLimit = retainingEntries ? Int.max / 2 : pageLimit * pageBytes * 3 / 4
    }

    deinit { connection.withLock { if let db = $0.database { sqlite3_close(db) } } }

    package func read(_ key: Data) throws -> Data? {
        try access { db, pending in
            let record = try statement(db, "SELECT payload FROM entries WHERE key=?", key: key) { query -> Data? in
                let step = sqlite3_step(query)
                guard step != SQLITE_DONE else { return nil }
                guard step == SQLITE_ROW else { throw failure(db) }
                let count = Int(sqlite3_column_bytes(query, 0))
                guard count > 0, count <= TerrainPacketCodec.maximumBytes + TerrainPacketCodec.recordOverheadBytes,
                    let bytes = sqlite3_column_blob(query, 0)
                else {
                    return Data()
                }
                return Data(bytes: bytes, count: count)
            }
            if record != nil {
                let pendingUseLimit = 128
                if pending.count >= pendingUseLimit { try flush(db, pending: &pending) }
                pending[key] = now()
                if pending.count >= pendingUseLimit { try flush(db, pending: &pending) }
            }
            return record
        }
    }

    package func remove(_ key: Data) throws {
        try access { db, pending in
            try statement(db, "DELETE FROM entries WHERE key=?", key: key) { try done(db, $0) }
            pending[key] = nil
        }
    }

    package func flush() throws {
        try connection.withLock { value in
            if let db = value.database { try flush(db, pending: &value.pendingUses) }
        }
    }

    package func write(_ data: Data, key: Data) throws -> Bool {
        guard data.count + key.count + 64 <= payloadLimit else { return false }
        try access { db, pending in
            try transaction(db) {
                try touch(db, uses: pending)
                try statement(db, "DELETE FROM entries WHERE key=?", key: key) { try done(db, $0) }
                var bytes = try statement(db, "SELECT bytes FROM budget") { query in
                    guard sqlite3_step(query) == SQLITE_ROW else { throw failure(db) }
                    return Int(sqlite3_column_int64(query, 0))
                }
                while bytes + data.count + key.count + 64 > payloadLimit {
                    let removed = try statement(db, "SELECT length(payload)+length(key)+64 FROM entries ORDER BY used LIMIT 1") { query in
                        sqlite3_step(query) == SQLITE_ROW ? Int(sqlite3_column_int64(query, 0)) : 0
                    }
                    guard removed > 0 else { throw WorldError.invalid("Invalid terrain cache budget") }
                    try execute(db, "DELETE FROM entries WHERE key=(SELECT key FROM entries ORDER BY used LIMIT 1)")
                    bytes -= removed
                }
                try statement(db, "INSERT INTO entries(key,payload,used) VALUES(?,?,?)", key: key) { query in
                    try bind(data, to: query, index: 2, db: db)
                    try SQLiteStatement.bind(.integer(now()), to: query, index: 3, failure: { self.failure(db) })
                    try done(db, query)
                }
            }
            pending.removeAll(keepingCapacity: true)
        }
        return true
    }

    private func access<T: Sendable>(_ body: @Sendable (OpaquePointer, inout [Data: Int64]) throws -> T) throws -> T {
        try connection.withLock { value in
            if value.database == nil {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var db: OpaquePointer?
                let status = sqlite3_open_v2(
                    directory.appendingPathComponent("terrain-v1.sqlite").path, &db,
                    SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
                guard status == SQLITE_OK, let db else {
                    if let db { sqlite3_close(db) }
                    throw WorldError.invalid("Cannot open terrain cache")
                }
                do {
                    sqlite3_busy_timeout(db, 100)
                    try execute(db, "PRAGMA journal_mode=DELETE; PRAGMA synchronous=NORMAL; PRAGMA max_page_count=\(pageLimit)")
                    try execute(
                        db,
                        """
                        CREATE TABLE IF NOT EXISTS entries(key BLOB PRIMARY KEY,payload BLOB NOT NULL,used INTEGER NOT NULL) WITHOUT ROWID;
                        CREATE INDEX IF NOT EXISTS oldest ON entries(used);
                        CREATE TABLE IF NOT EXISTS budget(bytes INTEGER NOT NULL);
                        INSERT INTO budget SELECT 0 WHERE NOT EXISTS(SELECT 1 FROM budget);
                        CREATE TRIGGER IF NOT EXISTS added AFTER INSERT ON entries BEGIN UPDATE budget SET bytes=bytes+length(new.payload)+length(new.key)+64; END;
                        CREATE TRIGGER IF NOT EXISTS removed AFTER DELETE ON entries BEGIN UPDATE budget SET bytes=bytes-length(old.payload)-length(old.key)-64; END;
                        """)
                    value.database = db
                } catch {
                    sqlite3_close(db)
                    throw error
                }
            }
            return try body(value.database!, &value.pendingUses)
        }
    }

    private func statement<T>(_ db: OpaquePointer, _ sql: String, key: Data? = nil, _ body: (OpaquePointer) throws -> T) throws -> T {
        try SQLiteStatement.with(db, sql: sql, values: key.map { [.blob($0)] } ?? [], failure: { self.failure(db) }, body: body)
    }
    private func bind(_ data: Data, to query: OpaquePointer, index: Int32, db: OpaquePointer) throws {
        try SQLiteStatement.bind(.blob(data), to: query, index: index, failure: { self.failure(db) })
    }
    private func touch(_ db: OpaquePointer, uses: [Data: Int64]) throws {
        guard !uses.isEmpty else { return }
        try statement(db, "UPDATE entries SET used=max(used,?2) WHERE key=?1") { query in
            for (key, time) in uses {
                try bind(key, to: query, index: 1, db: db)
                try SQLiteStatement.bind(.integer(time), to: query, index: 2, failure: { self.failure(db) })
                try done(db, query)
                guard sqlite3_reset(query) == SQLITE_OK else { throw failure(db) }
            }
        }
    }
    private func flush(_ db: OpaquePointer, pending: inout [Data: Int64]) throws {
        guard !pending.isEmpty else { return }
        try transaction(db) { try touch(db, uses: pending) }
        pending.removeAll(keepingCapacity: true)
    }
    private func transaction<T>(_ db: OpaquePointer, _ body: () throws -> T) throws -> T {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute(db, "COMMIT")
            return result
        } catch {
            try? execute(db, "ROLLBACK")
            throw error
        }
    }
    private func done(_ db: OpaquePointer, _ query: OpaquePointer) throws {
        guard sqlite3_step(query) == SQLITE_DONE else { throw failure(db) }
    }
    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure(db) }
    }
    private func failure(_ db: OpaquePointer) -> WorldError { .invalid("Terrain cache: \(String(cString: sqlite3_errmsg(db)))") }
    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000_000) }
}
