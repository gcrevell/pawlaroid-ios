import Photos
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
        """
        CREATE TABLE uploads (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            local_id TEXT NOT NULL,
            taken_at REAL,
            asset_id INTEGER,
            type TEXT NOT NULL,
            sha256 TEXT NOT NULL,
            size INTEGER NOT NULL,
            export TEXT NOT NULL,
            state INTEGER NOT NULL,
            tries INTEGER NOT NULL DEFAULT 0,
            next_try_at REAL,
            UNIQUE (local_id, type, sha256)
        ) STRICT;
        CREATE INDEX uploads_in_order ON uploads (state, taken_at DESC, local_id);
        CREATE INDEX uploads_by_photo ON uploads (local_id, state)
        """,
        """
        CREATE TABLE full_sync (finished_at REAL) STRICT;
        INSERT INTO full_sync VALUES (NULL)
        """,
        """
        CREATE TABLE known_photos (
            local_id TEXT PRIMARY KEY,
            cloud_id TEXT,
            modified_at REAL,
            file_types TEXT NOT NULL
        ) STRICT
        """,
        "CREATE TABLE described_photos (local_id TEXT PRIMARY KEY) STRICT",
        "ALTER TABLE uploads ADD COLUMN modified_at REAL",
        """
        CREATE TABLE refused_photos (local_id TEXT PRIMARY KEY) STRICT;
        ALTER TABLE uploads ADD COLUMN waits INTEGER NOT NULL DEFAULT 0
        """,
        "ALTER TABLE full_sync ADD COLUMN backed_up_at REAL",
    ]

    nonisolated let exports: URL
    private let file: URL
    private var database: SQLiteDatabase
    private var watchers: [AsyncStream<String?>.Continuation] = []

    init(folder: URL = BackupStore.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        exports = folder.appending(path: "Exports", directoryHint: .isDirectory)
        file = folder.appending(path: "backup.sqlite")
        database = try Self.open(file, exports: exports)
    }

    deinit {
        watchers.forEach { $0.finish() }
    }

    /// Starts over when the file is damaged, since a full sync fills the index again and the next backup fills the queue.
    private static func open(_ file: URL, exports: URL) throws -> SQLiteDatabase {
        do {
            return try migrated(file)
        } catch let error as SQLiteError where error.isDamage {
            return try startedOver(file, exports: exports)
        }
    }

    private static func startedOver(_ file: URL, exports: URL) throws -> SQLiteDatabase {
        try? FileManager.default.removeItem(at: exports)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent().appending(path: "\(file.lastPathComponent)-journal"))
        try FileManager.default.removeItem(at: file)
        return try migrated(file)
    }

    private static func migrated(_ file: URL) throws -> SQLiteDatabase {
        let database = try SQLiteDatabase(file: file)
        try database.migrate(migrations)
        return database
    }

    /// For when an account signs out, since the next one's photos and server can be others.
    func deleteEverything() throws {
        defer { tellWatchers(nil) }
        try? FileManager.default.removeItem(at: exports)
        do {
            try database.transaction {
                for table in ["stored_assets", "uploads", "known_photos", "described_photos", "refused_photos"] {
                    try database.run("DELETE FROM \(table)")
                }
                try database.run("UPDATE full_sync SET finished_at = NULL, backed_up_at = NULL")
            }
        } catch {
            database = try Self.startedOver(file, exports: exports)
        }
    }

    /// Like the server's lookup, a local ID finds only an asset that has no cloud ID.
    func assets(cloudIds: [String], localIds: [String]) throws -> [StoredAsset] {
        try assets(
            """
            cloud_id IN (SELECT value FROM json_each(?))
                OR (cloud_id IS NULL AND local_id IN (SELECT value FROM json_each(?)))
            """,
            [json(cloudIds), json(localIds)]
        )
    }

    private func assets(_ condition: String, _ values: [(any SQLiteValue)?]) throws -> [StoredAsset] {
        let decoder = JSONDecoder()
        return try database.query(
            "SELECT id, cloud_id, local_id, modified_at, files FROM stored_assets WHERE \(condition) ORDER BY id", values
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

    /// The IDs of every asset the server has a file of.
    func storedIds() throws -> [(localId: String, cloudId: String?)] {
        try database.query("SELECT local_id, cloud_id FROM stored_assets WHERE files <> '[]'") { ($0.text(0) ?? "", $0.text(1)) }
    }

    func update(_ assets: [StoredAsset]) throws {
        try database.transaction { try write(assets) }
        tellWatchers(nil)
    }

    /// Starts the file over if it's damaged, because opening it doesn't read all of it.
    func replaceAll(with assets: [StoredAsset], at finished: Date) throws {
        try Task.checkCancellation()
        do {
            try replaceIndex(with: assets, at: finished)
        } catch let error as SQLiteError where error.isDamage {
            database = try Self.startedOver(file, exports: exports)
            try replaceIndex(with: assets, at: finished)
        }
        tellWatchers(nil)
    }

    private func replaceIndex(with assets: [StoredAsset], at finished: Date) throws {
        try database.transaction {
            try database.run("DELETE FROM stored_assets")
            try write(assets)
            try database.run("UPDATE full_sync SET finished_at = ?", [finished.timeIntervalSinceReferenceDate])
        }
    }

    func lastFullSync() throws -> Date? {
        try database.query("SELECT finished_at FROM full_sync") { $0.double(0) }[0].map(Date.init(timeIntervalSinceReferenceDate:))
    }

    func finishBackup(at finished: Date = .now) throws {
        try setLastBackup(finished)
        tellWatchers(nil)
    }

    private func setLastBackup(_ finished: Date) throws {
        try database.run("UPDATE full_sync SET backed_up_at = ?", [finished.timeIntervalSinceReferenceDate])
    }

    /// When a backup last finished, or a file after it.
    func lastBackup() throws -> Date? {
        try database.query("SELECT backed_up_at FROM full_sync") { $0.double(0) }[0].map(Date.init(timeIntervalSinceReferenceDate:))
    }

    /// By local ID. Leaves out photos nobody has asked PhotoKit about.
    func knownPhotos(localIds: [String]) throws -> [String: KnownPhoto] {
        let decoder = JSONDecoder()
        let photos = try database.query(
            "SELECT local_id, cloud_id, modified_at, file_types FROM known_photos WHERE local_id IN (SELECT value FROM json_each(?))",
            [json(localIds)]
        ) { row in
            KnownPhoto(
                localId: row.text(0) ?? "",
                cloudId: row.text(1),
                modifiedAt: row.double(2).map(Date.init(timeIntervalSinceReferenceDate:)),
                fileTypes: Set(try decoder.decode([Int].self, from: Data((row.text(3) ?? "").utf8)).compactMap(PHAssetResourceType.init))
            )
        }
        return Dictionary(uniqueKeysWithValues: photos.map { ($0.localId, $0) })
    }

    func remember(_ photos: [KnownPhoto]) throws {
        try database.transaction {
            for photo in photos {
                try database.run(
                    "INSERT OR REPLACE INTO known_photos (local_id, cloud_id, modified_at, file_types) VALUES (?, ?, ?, ?)",
                    [photo.localId, photo.cloudId, photo.modifiedAt?.timeIntervalSinceReferenceDate, json(photo.fileTypes.map(\.rawValue))]
                )
            }
        }
        photos.map(\.localId).forEach(tellWatchers)
    }

    /// Call it before the server hears about a photo. `add` ends it, so what's left are photos whose files never got to the queue.
    func startDescribing(_ localId: String) throws {
        try database.run("INSERT OR IGNORE INTO described_photos VALUES (?)", [localId])
    }

    func cutOffPhotos(localIds: [String]) throws -> Set<String> {
        Set(try database.query(
            "SELECT local_id FROM described_photos WHERE local_id IN (SELECT value FROM json_each(?))", [json(localIds)]
        ) { $0.text(0) ?? "" })
    }

    /// Takes all the files a photo needs now, in place of its failed and uploaded ones.
    /// A file that's already waiting only gets the photo's new date, unless its asset ID changes, which queues it again.
    /// Returns the names of the exports the queue doesn't need anymore. The index gets `stored` in the same transaction.
    func add(
        _ files: [Upload.File], for localId: String, as state: Upload.State = .queued, indexing stored: StoredAsset? = nil
    ) throws -> Set<String> {
        var unneeded = Set(files.map(\.export))
        var changed: [String] = []
        try database.transaction {
            changed = try database.query(
                "DELETE FROM uploads WHERE local_id = ? AND state IN (?, ?) RETURNING export",
                [localId, Upload.State.failed.rawValue, Upload.State.uploaded.rawValue]
            ) { $0.text(0) ?? "" }
            unneeded.formUnion(changed)
            for file in files {
                changed += try database.query(
                    """
                    INSERT INTO uploads (local_id, taken_at, modified_at, asset_id, type, sha256, size, export, state)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT DO UPDATE SET asset_id = excluded.asset_id, state = excluded.state, next_try_at = NULL
                    WHERE asset_id <> excluded.asset_id
                    RETURNING export
                    """,
                    [
                        localId, file.takenAt?.timeIntervalSinceReferenceDate, file.modifiedAt?.timeIntervalSinceReferenceDate, file.assetId,
                        file.type, file.sha256, file.size, file.export, state.rawValue,
                    ]
                ) { $0.text(0) ?? "" }
                try database.run(
                    "UPDATE uploads SET modified_at = ? WHERE local_id = ? AND type = ? AND sha256 = ? AND asset_id = ?",
                    [file.modifiedAt?.timeIntervalSinceReferenceDate, localId, file.type, file.sha256, file.assetId]
                )
            }
            if let stored { try write([stored]) }
            try forgetRefusal(localId)
            try database.run("DELETE FROM described_photos WHERE local_id = ?", [localId])
            unneeded.subtract(try database.query("SELECT export FROM uploads WHERE local_id = ?", [localId]) { $0.text(0) ?? "" })
        }
        if stored != nil || !changed.isEmpty { tellWatchers(localId) }
        return unneeded
    }

    /// The newest photo first, with its files together.
    func nextUploads(limit: Int, at now: Date = .now) throws -> [Upload] {
        try uploads(
            "state = ? AND (next_try_at IS NULL OR next_try_at <= ?) ORDER BY taken_at DESC, local_id, id LIMIT ?",
            [Upload.State.queued.rawValue, now.timeIntervalSinceReferenceDate, limit]
        )
    }

    func nextTryAt() throws -> Date? {
        try database.query("SELECT MIN(next_try_at) FROM uploads WHERE state = ?", [Upload.State.queued.rawValue]) { $0.double(0) }[0]
            .map(Date.init(timeIntervalSinceReferenceDate:))
    }

    func endWaits() throws {
        try database.run("UPDATE uploads SET next_try_at = NULL WHERE state = ?", [Upload.State.queued.rawValue])
    }

    func uploading() throws -> [Upload] {
        try uploads("state = ?", [Upload.State.uploading.rawValue])
    }

    /// The size of each export that's still to be uploaded, by name.
    func waitingExports() throws -> [String: Int] {
        Dictionary(uniqueKeysWithValues: try database.query(
            "SELECT export, size FROM uploads WHERE state IN (?, ?)", [Upload.State.queued.rawValue, Upload.State.uploading.rawValue]
        ) { ($0.text(0) ?? "", $0.int(1)) })
    }

    func upload(_ id: Int) throws -> Upload? {
        try uploads("id = ?", [id]).first
    }

    /// All of each photo's files in the queue, by local ID.
    func uploads(localIds: [String]) throws -> [String: [Upload]] {
        Dictionary(grouping: try uploads("local_id IN (SELECT value FROM json_each(?))", [json(localIds)]), by: \.localId)
    }

    private func uploads(_ condition: String, _ values: [(any SQLiteValue)?]) throws -> [Upload] {
        try database.query(
            "SELECT id, local_id, taken_at, asset_id, type, sha256, size, export, state, tries, modified_at, waits FROM uploads WHERE \(condition)", values
        ) { row in
            Upload(
                id: row.int(0),
                localId: row.text(1) ?? "",
                file: Upload.File(
                    takenAt: row.double(2).map(Date.init(timeIntervalSinceReferenceDate:)),
                    modifiedAt: row.double(10).map(Date.init(timeIntervalSinceReferenceDate:)),
                    assetId: row.isNull(3) ? nil : row.int(3),
                    type: row.text(4) ?? "",
                    sha256: row.text(5) ?? "",
                    size: row.int(6),
                    export: row.text(7) ?? ""
                ),
                state: Upload.State(rawValue: row.int(8)) ?? .failed,
                tries: row.int(9),
                waits: row.int(11)
            )
        }
    }

    /// Each move to `uploading` counts as a try, and each `nextTryAt` as a wait. An uploaded file stays uploaded.
    func move(_ id: Int, to state: Upload.State, nextTryAt: Date? = nil) throws {
        try database.query(
            """
            UPDATE uploads SET state = ?2, next_try_at = ?3, tries = tries + (?2 = ?4), waits = waits + (?3 IS NOT NULL)
            WHERE id = ?1 AND state <> ?5 AND (state, next_try_at) IS NOT (?2, ?3)
            RETURNING local_id
            """,
            [
                id, state.rawValue, nextTryAt?.timeIntervalSinceReferenceDate,
                Upload.State.uploading.rawValue, Upload.State.uploaded.rawValue,
            ]
        ) { $0.text(0) ?? "" }.forEach(tellWatchers)
    }

    /// Leaves alone the ones that aren't uploading anymore.
    func requeue(_ ids: Set<Int>) throws {
        try database.query(
            "UPDATE uploads SET state = ? WHERE state = ? AND id IN (SELECT value FROM json_each(?)) RETURNING local_id",
            [Upload.State.queued.rawValue, Upload.State.uploading.rawValue, json(ids)]
        ) { $0.text(0) ?? "" }.forEach(tellWatchers)
    }

    /// The index gets the file too. One from an earlier edit can finish after a newer description that leaves it out.
    func markStored(_ upload: Upload, at now: Date = .now) throws {
        try database.transaction {
            try database.run("UPDATE uploads SET state = ?, next_try_at = NULL WHERE id = ?", [Upload.State.uploaded.rawValue, upload.id])
            let file = upload.file
            try write(assets("id = ?", [file.assetId]).filter { asset in
                !asset.files.contains { $0.type == file.type && $0.sha256 == file.sha256 }
            }.map { asset in
                let isNewest = asset.isCurrent(for: file.modifiedAt) && !asset.isNewer(than: file.modifiedAt)
                return StoredAsset(
                    id: asset.id, cloudId: asset.cloudId, localId: asset.localId, modifiedAt: asset.modifiedAt,
                    files: asset.files + [.init(type: file.type, sha256: file.sha256, isNewest: isNewest)])
            })
            try forgetRefusal(upload.localId)
            try setLastBackup(now)
        }
        tellWatchers(upload.localId)
    }

    /// Does nothing while the photo has files left to upload.
    private func forgetRefusal(_ localId: String) throws {
        try database.run(
            "DELETE FROM refused_photos WHERE local_id = ?1 AND NOT EXISTS (SELECT 1 FROM uploads WHERE local_id = ?1 AND state <> ?2)",
            [localId, Upload.State.uploaded.rawValue]
        )
    }

    /// Returns whether it's the first time for the photo since it last had nothing left to upload.
    /// An upload that isn't in the queue anymore, as after signing out, leaves no mark.
    func refuse(_ upload: Upload) throws -> Bool {
        var isFirst = false
        try database.transaction {
            isFirst = try !database.query(
                "INSERT OR IGNORE INTO refused_photos SELECT local_id FROM uploads WHERE id = ? RETURNING 1", [upload.id]
            ) { _ in }.isEmpty
            try move(upload.id, to: .failed)
        }
        return isFirst
    }

    /// Leaves out photos that aren't in the queue.
    func uploadStates(localIds: [String]) throws -> [String: Upload.State] {
        let states = try database.query(
            "SELECT local_id, MAX(state) FROM uploads WHERE local_id IN (SELECT value FROM json_each(?)) GROUP BY local_id",
            [json(localIds)]
        ) { ($0.text(0) ?? "", Upload.State(rawValue: $0.int(1)) ?? .failed) }
        return Dictionary(uniqueKeysWithValues: states)
    }

    /// Counts photos, not files.
    func uploadTotals() throws -> [Upload.State: Int] {
        let totals = try database.query(
            "SELECT state, COUNT(*) FROM (SELECT MAX(state) AS state FROM uploads GROUP BY local_id) GROUP BY state"
        ) { (Upload.State(rawValue: $0.int(0)) ?? .failed, $0.int(1)) }
        return Dictionary(uniqueKeysWithValues: totals)
    }

    /// The photo's local ID for each change to the queue or index from now on, or nil when any photo may have changed.
    func changes() -> AsyncStream<String?> {
        let (changes, watcher) = AsyncStream.makeStream(of: String?.self)
        watchers.append(watcher)
        return changes
    }

    private func tellWatchers(_ localId: String?) {
        watchers.removeAll { if case .terminated = $0.yield(localId) { true } else { false } }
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
