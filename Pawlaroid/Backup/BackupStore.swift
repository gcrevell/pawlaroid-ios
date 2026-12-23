import Foundation
import SQLite3

actor BackupStore {
    static let folder = URL.applicationSupportDirectory.appending(path: "Backup", directoryHint: .isDirectory)

    private static let migrations = [
        """
        CREATE TABLE stored_assets (
            id INTEGER PRIMARY KEY,
            cloud_id TEXT,
            local_id TEXT NOT NULL,
            modified_at REAL,
            files TEXT NOT NULL
        ) STRICT;
        CREATE UNIQUE INDEX stored_assets_by_cloud_id ON stored_assets (cloud_id) WHERE cloud_id IS NOT NULL;
        CREATE UNIQUE INDEX stored_assets_by_local_id ON stored_assets (local_id) WHERE cloud_id IS NULL
        """,
    ]

    private let database: SQLiteDatabase

    init(folder: URL = BackupStore.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        database = try Self.open(folder.appending(path: "backup.sqlite"))
    }

    /// Starts over when the file is damaged, since a full sync fills the index again.
    private static func open(_ file: URL) throws -> SQLiteDatabase {
        do {
            return try migrated(file)
        } catch let error as SQLiteError where [SQLITE_NOTADB, SQLITE_CORRUPT].contains(error.status) {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent().appending(path: "\(file.lastPathComponent)-journal"))
            try FileManager.default.removeItem(at: file)
            return try migrated(file)
        }
    }

    private static func migrated(_ file: URL) throws -> SQLiteDatabase {
        let database = try SQLiteDatabase(file: file)
        try database.migrate(migrations)
        return database
    }

    /// Like the server's lookup, a local ID finds only an asset that has no cloud ID.
    func assets(cloudIds: [String], localIds: [String]) throws -> [StoredAsset] {
        let decoder = JSONDecoder()
        return try database.query(
            """
            SELECT id, cloud_id, local_id, modified_at, files FROM stored_assets
            WHERE cloud_id IN (SELECT value FROM json_each(?))
                OR (cloud_id IS NULL AND local_id IN (SELECT value FROM json_each(?)))
            ORDER BY id
            """,
            [json(cloudIds), json(localIds)]
        ) { row in
            StoredAsset(
                id: row.int(0),
                cloudId: row.text(1),
                localId: row.text(2) ?? "",
                modifiedAt: row.double(3).map(Date.init(timeIntervalSinceReferenceDate:)),
                files: try decoder.decode([StoredAsset.File].self, from: Data((row.text(4) ?? "").utf8))
            )
        }
    }

    func update(_ assets: [StoredAsset]) throws {
        try database.transaction { try write(assets) }
    }

    func replaceAll(with assets: [StoredAsset]) throws {
        try database.transaction {
            try database.run("DELETE FROM stored_assets")
            try write(assets)
        }
    }

    private func write(_ assets: [StoredAsset]) throws {
        for asset in assets {
            try database.run(
                "INSERT OR REPLACE INTO stored_assets (id, cloud_id, local_id, modified_at, files) VALUES (?, ?, ?, ?, ?)",
                [asset.id, asset.cloudId, asset.localId, asset.modifiedAt?.timeIntervalSinceReferenceDate, json(asset.files)]
            )
        }
    }

    private func json(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}
