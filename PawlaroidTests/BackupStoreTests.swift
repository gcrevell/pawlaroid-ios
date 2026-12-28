import Foundation
import Testing
@testable import Pawlaroid

final class BackupStoreTests {
    let folder = URL.temporaryDirectory.appending(path: "BackupStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let inICloud = StoredAsset(
        id: 1,
        cloudId: "cloud:001:abc/+=",
        localId: "A/L0/001",
        modifiedAt: Date(timeIntervalSince1970: 1_796_600_400.123),
        files: [.init(type: "photo", sha256: "aa"), .init(type: "pairedVideo", sha256: "bb")]
    )
    let onlyHere = StoredAsset(id: 2, cloudId: nil, localId: "B/L0/001", modifiedAt: nil, files: [])

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("Assets come back whole by cloud ID, and by local ID when they have no cloud ID")
    func foundByID() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([inICloud, onlyHere])

        #expect(try await store.assets(cloudIds: ["cloud:001:abc/+=", "unknown"], localIds: []) == [inICloud])
        #expect(try await store.assets(cloudIds: [], localIds: ["B/L0/001", "unknown"]) == [onlyHere])
        #expect(try await store.assets(cloudIds: ["cloud:001:abc/+="], localIds: ["B/L0/001"]) == [inICloud, onlyHere])
        #expect(try await store.assets(cloudIds: ["B/L0/001"], localIds: ["A/L0/001"]) == [])
    }

    @Test("An update changes one asset and leaves the others")
    func updateChangesOne() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([inICloud, onlyHere])
        let edited = StoredAsset(id: 2, cloudId: "cloud:2", localId: "B/L0/001", modifiedAt: .now, files: [.init(type: "photo", sha256: "cc")])

        try await store.update([edited])

        #expect(try await everything(in: store) == [inICloud, edited])
    }

    @Test("An asset with a new id on the server takes the place of the old one", arguments: ["cloud:1", nil])
    func newServerID(cloudId: String?) async throws {
        let store = try BackupStore(folder: folder)
        let old = StoredAsset(id: 1, cloudId: cloudId, localId: "A/L0/001", modifiedAt: nil, files: [])
        let new = StoredAsset(id: 9, cloudId: cloudId, localId: "A/L0/001", modifiedAt: nil, files: [])
        try await store.update([old])

        try await store.update([new])

        #expect(try await store.assets(cloudIds: ["cloud:1"], localIds: ["A/L0/001"]) == [new])
    }

    @Test("Replacing everything removes what isn't in the new list")
    func replaceRemovesTheRest() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([inICloud])

        try await store.replaceAll(with: [onlyHere], at: .now)

        #expect(try await everything(in: store) == [onlyHere])
    }

    @Test("A replace that fails partway keeps the old index")
    func failedReplaceKeepsTheOld() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([inICloud])
        try SQLiteDatabase(file: databaseFile).run(
            "CREATE TRIGGER fail BEFORE INSERT ON stored_assets WHEN NEW.id = 3 BEGIN SELECT RAISE(ABORT, 'disk full'); END"
        )
        let refused = StoredAsset(id: 3, cloudId: "cloud:3", localId: "C/L0/001", modifiedAt: nil, files: [])

        await #expect(throws: SQLiteError.self) { try await store.replaceAll(with: [self.onlyHere, refused], at: .now) }

        #expect(try await everything(in: store) == [inICloud])
        try await store.update([onlyHere])
        #expect(try await everything(in: BackupStore(folder: folder)) == [inICloud, onlyHere])
    }

    @Test("A canceled replace keeps the old index")
    func canceledReplace() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([inICloud])
        let replacing = Task { [onlyHere] in
            withUnsafeCurrentTask { $0?.cancel() }
            try await store.replaceAll(with: [onlyHere], at: .now)
        }

        await #expect(throws: CancellationError.self) { try await replacing.value }

        #expect(try await everything(in: store) == [inICloud])
    }

    @Test("Everything is still there after closing and opening")
    func keptAfterReopening() async throws {
        try await BackupStore(folder: folder).update([inICloud, onlyHere])

        #expect(try await everything(in: BackupStore(folder: folder)) == [inICloud, onlyHere])
    }

    @Test("The index keeps whether a file is in the newest description, and files saved before it did still load")
    func isNewestKept() async throws {
        let asset = asset(files: [.init(type: "photo", sha256: "aa", isNewest: true), .init(type: "fullSizePhoto", sha256: "bb", isNewest: false)])
        try await BackupStore(folder: folder).update([asset])
        try SQLiteDatabase(file: databaseFile).run(
            #"INSERT INTO stored_assets VALUES (2, NULL, 'B/L0/001', NULL, '[{"type":"photo","sha256":"cc"}]')"#)

        let files = try await everything(in: BackupStore(folder: folder)).map(\.files)

        #expect(files == [asset.files, [.init(type: "photo", sha256: "cc")]])
    }

    @Test("An uploaded file is the newest only if the photo's newest description lists it")
    func newestOnceUploaded() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file("photo", at: edited), file("fullSizePhoto", at: edited)], for: "A/L0/001", indexing: asset(at: edited))
        // The first edit is still waiting when the second one is described.
        _ = try await store.add([file("photo", at: edited + 60)], for: "A/L0/001", indexing: asset(at: edited + 60))

        for upload in try await store.nextUploads(limit: 2) { try await store.markStored(upload) }

        #expect(try await everything(in: store).first?.files == [
            .init(type: "photo", sha256: "photo", isNewest: true), .init(type: "fullSizePhoto", sha256: "fullSizePhoto", isNewest: false),
        ])
    }

    @Test("A description the server refused doesn't change a waiting file's date")
    func refusedDescription() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file("photo", at: edited)], for: "A/L0/001", indexing: asset(at: edited))

        _ = try await store.add([file("photo", at: edited + 60, assetId: nil)], for: "A/L0/001", as: .failed)

        #expect(try await store.nextUploads(limit: 1).map(\.file.modifiedAt) == [edited])
    }

    @Test("A file the index already has isn't added twice, whatever it says of the newest description", arguments: [true, false, nil])
    func alreadyIndexed(isNewest: Bool?) async throws {
        let store = try BackupStore(folder: folder)
        let asset = asset(at: edited, files: [.init(type: "photo", sha256: "photo", isNewest: isNewest)])
        _ = try await store.add([file("photo", at: edited)], for: "A/L0/001", indexing: asset)

        try await store.markStored(try #require(try await store.nextUploads(limit: 1).first))

        #expect(try await everything(in: store) == [asset])
    }

    @Test("Its folder, and so its file, is left out of the phone's backup")
    func leftOutOfBackups() throws {
        _ = try BackupStore(folder: folder)

        #expect(FileManager.default.fileExists(atPath: databaseFile.path(percentEncoded: false)))
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(BackupStore.folder.deletingLastPathComponent().path == URL.applicationSupportDirectory.path)
    }

    @Test("A damaged file is replaced with an empty one", arguments: [0, 4096])
    func damagedFile(intactBytes: Int) async throws {
        try await BackupStore(folder: folder).update([inICloud])
        let intact = try Data(contentsOf: databaseFile).prefix(intactBytes)
        try (intact + Data(repeating: 7, count: 4096)).write(to: databaseFile)
        let journal = folder.appending(path: "backup.sqlite-journal")
        try Data("old".utf8).write(to: journal)

        let store = try BackupStore(folder: folder)

        #expect(!FileManager.default.fileExists(atPath: journal.path(percentEncoded: false)))
        #expect(try await everything(in: store) == [])
        try await store.update([onlyHere])
        #expect(try await everything(in: BackupStore(folder: folder)) == [onlyHere])
    }

    @Test("A file that can't be read for now is left alone")
    func unreadableFile() async throws {
        try await BackupStore(folder: folder).update([inICloud])
        let path = databaseFile.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)

        #expect(throws: SQLiteError.self) { try BackupStore(folder: self.folder) }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try await everything(in: BackupStore(folder: folder)) == [inICloud])
    }

    @Test("60,000 assets are written and found in one call each", .timeLimit(.minutes(1)))
    func wholeLibrary() async throws {
        let store = try BackupStore(folder: folder)
        let library = (1...60_000).map { id in
            StoredAsset(id: id, cloudId: id.isMultiple(of: 2) ? "cloud:\(id)" : nil, localId: "\(id)/L0/001", modifiedAt: nil, files: inICloud.files)
        }

        try await store.replaceAll(with: library, at: .now)

        #expect(try await store.assets(cloudIds: library.compactMap(\.cloudId), localIds: library.map(\.localId)) == library)
    }

    private let edited = Date(timeIntervalSince1970: 1_796_600_400.1234)

    /// The server keeps milliseconds.
    private func asset(at modifiedAt: Date? = nil, files: [StoredAsset.File] = []) -> StoredAsset {
        StoredAsset(id: 1, cloudId: nil, localId: "A/L0/001", modifiedAt: modifiedAt.map { $0 - 0.0004 }, files: files)
    }

    private func file(_ type: String, at modifiedAt: Date, assetId: Int? = 1) -> Upload.File {
        Upload.File(takenAt: nil, modifiedAt: modifiedAt, assetId: assetId, type: type, sha256: type, size: 1, export: UUID().uuidString)
    }

    private var databaseFile: URL { folder.appending(path: "backup.sqlite") }

    private func everything(in store: BackupStore) async throws -> [StoredAsset] {
        try await store.assets(cloudIds: ["cloud:001:abc/+=", "cloud:2", "cloud:3"], localIds: ["A/L0/001", "B/L0/001", "C/L0/001"])
    }
}
