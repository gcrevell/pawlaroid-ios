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

    @Test("Everything is still there after closing and opening")
    func keptAfterReopening() async throws {
        try await BackupStore(folder: folder).update([inICloud, onlyHere])

        #expect(try await everything(in: BackupStore(folder: folder)) == [inICloud, onlyHere])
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

    @Test("Replacing everything starts a file over when the damage shows only then")
    func damageFoundByReplacing() async throws {
        try await BackupStore(folder: folder).update([inICloud])
        let size = try Data(contentsOf: databaseFile).count
        try (Data(contentsOf: databaseFile).prefix(4096) + Data(repeating: 7, count: size - 4096)).write(to: databaseFile)
        let store = try BackupStore(folder: folder)
        try FileManager.default.createDirectory(at: store.exports, withIntermediateDirectories: true)

        let finished = Date(timeIntervalSince1970: 1_796_602_800)
        try await store.replaceAll(with: [onlyHere], at: finished)

        #expect(!FileManager.default.fileExists(atPath: store.exports.path(percentEncoded: false)))
        try await store.update([inICloud])
        let reopened = try BackupStore(folder: folder)
        #expect(try await everything(in: reopened) == [inICloud, onlyHere])
        #expect(try await reopened.lastFullSync() == finished)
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

    private var databaseFile: URL { folder.appending(path: "backup.sqlite") }

    private func everything(in store: BackupStore) async throws -> [StoredAsset] {
        try await store.assets(cloudIds: ["cloud:001:abc/+=", "cloud:2", "cloud:3"], localIds: ["A/L0/001", "B/L0/001", "C/L0/001"])
    }
}
