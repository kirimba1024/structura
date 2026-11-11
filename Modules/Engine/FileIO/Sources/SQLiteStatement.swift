import Foundation
import SQLite3

package enum SQLiteValue: Sendable {
    case text(String)
    case integer(Int64)
    case blob(Data)
}

package enum SQLiteStatement {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    package static func with<T>(
        _ db: OpaquePointer?, sql: String, values: [SQLiteValue] = [],
        failure: () -> Error, body: (OpaquePointer) throws -> T
    ) throws -> T {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            try bind(value, to: statement, index: Int32(offset + 1), failure: failure)
        }
        return try body(statement)
    }

    package static func bind(_ value: SQLiteValue, to statement: OpaquePointer, index: Int32, failure: () -> Error) throws {
        let status: Int32
        switch value {
        case .text(let text):
            guard text.utf8.count <= Int(Int32.max) else { throw failure() }
            status = text.withCString { sqlite3_bind_text(statement, index, $0, Int32(text.utf8.count), transient) }
        case .integer(let integer):
            status = sqlite3_bind_int64(statement, index, integer)
        case .blob(let data):
            guard data.count <= Int(Int32.max) else { throw failure() }
            status = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
        }
        guard status == SQLITE_OK else { throw failure() }
    }
}
