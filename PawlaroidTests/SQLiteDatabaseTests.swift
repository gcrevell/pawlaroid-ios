import Foundation
import Testing
@testable import Pawlaroid

final class SQLiteDatabaseTests {
    let file = URL.temporaryDirectory.appending(path: "SQLiteDatabaseTests-\(UUID().uuidString).sqlite")

    deinit {
        try? FileManager.default.removeItem(at: file)
    }

    @Test("Values come back as they went in, and a reused statement keeps none of the last ones")
    func values() throws {
        let database = try SQLiteDatabase(file: file)
        try database.run("CREATE TABLE items (id INTEGER, name TEXT, size REAL) STRICT")
        let insert = "INSERT INTO items VALUES (?, ?, ?)"

        try database.run(insert, [Int.max, "Zoë's 📷", 0.1])
        try database.run(insert, [2])

        let rows = try database.query("SELECT id, name, size FROM items ORDER BY rowid") { ($0.int(0), $0.text(1), $0.double(2)) }
        #expect(rows.map(\.0) == [Int.max, 2])
        #expect(rows.map(\.1) == ["Zoë's 📷", nil])
        #expect(rows.map(\.2) == [0.1, nil])
    }

    @Test("A transaction that fails undoes all of it, and the next one works")
    func failedTransaction() throws {
        let database = try SQLiteDatabase(file: file)
        try database.run("CREATE TABLE numbers (number INTEGER UNIQUE)")
        let insert = "INSERT INTO numbers VALUES (?)"

        #expect(throws: SQLiteError.self) {
            try database.transaction {
                try database.run(insert, [1])
                try database.run(insert, [1])
            }
        }
        try database.transaction { try database.run(insert, [2]) }

        #expect(try numbers(in: SQLiteDatabase(file: file)) == [2])
    }

    @Test("Opening a file runs only the migrations it hasn't had")
    func migrations() throws {
        let first = "CREATE TABLE numbers (number INTEGER)"
        try SQLiteDatabase(file: file).migrate([first])

        let database = try SQLiteDatabase(file: file)
        #expect(throws: SQLiteError.self) { try database.migrate([first, "INSERT INTO numbers VALUES (1); nonsense"]) }
        try database.migrate([first, "INSERT INTO numbers VALUES (2)"])
        try database.migrate([first, "INSERT INTO numbers VALUES (2)"])

        #expect(try numbers(in: database) == [2])
    }

    @Test("A failure says what SQLite said")
    func errorText() throws {
        let database = try SQLiteDatabase(file: file)

        let error = try #require(throws: SQLiteError.self) { try database.run("SELECT * FROM missing") }

        #expect(error.localizedDescription == "The backup database failed: no such table: missing (1)")
    }

    private func numbers(in database: SQLiteDatabase) throws -> [Int] {
        try database.query("SELECT number FROM numbers") { $0.int(0) }
    }
}
