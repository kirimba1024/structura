import SQLite3
import WorldModel
import XCTest

@testable import FileIO

final class SQLiteStatementTests: XCTestCase {
    func testValuesAreBoundAsDataAndFailureReleasesStatement() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let failure = { WorldError.invalid("Query failed") }
        try SQLiteStatement.with(db, sql: "CREATE TABLE sample(name TEXT,value INTEGER)", failure: failure) {
            XCTAssertEqual(sqlite3_step($0), SQLITE_DONE)
        }
        let name = "record's λ OR 1=1"
        try SQLiteStatement.with(db, sql: "INSERT INTO sample VALUES(?,?)", values: [.text(name), .integer(42)], failure: failure) {
            XCTAssertEqual(sqlite3_step($0), SQLITE_DONE)
        }
        let value = try SQLiteStatement.with(db, sql: "SELECT value FROM sample WHERE name=?", values: [.text(name)], failure: failure) {
            XCTAssertEqual(sqlite3_step($0), SQLITE_ROW)
            return sqlite3_column_int64($0, 0)
        }
        XCTAssertEqual(value, 42)
        XCTAssertThrowsError(try SQLiteStatement.with(db, sql: "SELECT ?", values: [.integer(1), .integer(2)], failure: failure) { _ in })
        XCTAssertNil(sqlite3_next_stmt(db, nil))
        try SQLiteStatement.with(db, sql: "SELECT count(*) FROM sample", failure: failure) {
            XCTAssertEqual(sqlite3_step($0), SQLITE_ROW)
            XCTAssertEqual(sqlite3_column_int($0, 0), 1)
        }
    }
}
