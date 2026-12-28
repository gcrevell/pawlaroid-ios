import Foundation
import SQLite3

final class SQLiteDatabase {
    private var connection: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(file: URL) throws {
        try check(sqlite3_open(file.path(percentEncoded: false), &connection))
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(connection)
    }

    /// Runs the migrations this file hasn't had yet. `user_version` counts the ones it has.
    func migrate(_ migrations: [String]) throws {
        let done = try query("PRAGMA user_version") { $0.int(0) }[0]
        for (index, migration) in migrations.enumerated().dropFirst(done) {
            try transaction {
                try check(sqlite3_exec(connection, "\(migration); PRAGMA user_version = \(index + 1)", nil, nil, nil))
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func run(_ sql: String, _ values: [(any SQLiteValue)?] = []) throws {
        _ = try query(sql, values) { _ in }
    }

    func query<Result>(_ sql: String, _ values: [(any SQLiteValue)?] = [], row: (SQLiteRow) throws -> Result) throws -> [Result] {
        let statement = try prepared(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            if let value { try check(value.bind(to: statement, at: Int32(index + 1))) }
        }
        var results: [Result] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return results }
            if status != SQLITE_ROW { try check(status) }
            results.append(try row(SQLiteRow(statement: statement)))
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer? {
        if let statement = statements[sql] { return statement }
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(connection, sql, -1, &statement, nil))
        statements[sql] = statement
        return statement
    }

    private func check(_ status: Int32) throws {
        if status != SQLITE_OK { throw SQLiteError(status: status, message: String(cString: sqlite3_errmsg(connection))) }
    }
}

struct SQLiteRow {
    let statement: OpaquePointer?

    func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }

    func double(_ column: Int32) -> Double? { isNull(column) ? nil : sqlite3_column_double(statement, column) }

    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }

    func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
}

protocol SQLiteValue {
    func bind(to statement: OpaquePointer?, at index: Int32) -> Int32
}

extension Int: SQLiteValue {
    func bind(to statement: OpaquePointer?, at index: Int32) -> Int32 { sqlite3_bind_int64(statement, index, Int64(self)) }
}

extension Double: SQLiteValue {
    func bind(to statement: OpaquePointer?, at index: Int32) -> Int32 { sqlite3_bind_double(statement, index, self) }
}

extension String: SQLiteValue {
    func bind(to statement: OpaquePointer?, at index: Int32) -> Int32 {
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        return sqlite3_bind_text(statement, index, self, -1, copied)
    }
}

struct SQLiteError: Error, Sendable, LocalizedError {
    let status: Int32
    let message: String

    var isDamage: Bool { [SQLITE_NOTADB, SQLITE_CORRUPT].contains(status) }

    var errorDescription: String? { "The backup database failed: \(message) (\(status))" }
}
