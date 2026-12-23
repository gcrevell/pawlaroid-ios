import Foundation
import os
import Testing
@testable import Pawlaroid

final class FullSyncTests {
    private static let day: TimeInterval = 24 * 60 * 60

    private let folder = URL.temporaryDirectory.appending(path: "FullSyncTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let start = Date(timeIntervalSince1970: 1_796_602_800)
    private let old = StoredAsset(id: 1, cloudId: "cloud:1", localId: "A/L0/001", modifiedAt: nil, files: [])
    private let new = StoredAsset(id: 2, cloudId: "cloud:2", localId: "B/L0/001", modifiedAt: nil, files: [.init(type: "photo", sha256: "aa")])
    private let api = FakeAssetAPI()

    private var databaseFile: URL { folder.appending(path: "backup.sqlite") }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func syncedStore() async throws -> BackupStore {
        let store = try BackupStore(folder: folder)
        try await store.replaceAll(with: [old], at: start)
        return store
    }

    private func fullSync(_ store: BackupStore, daysLater days: Double = 0) -> FullSync {
        let now = start.addingTimeInterval(days * Self.day)
        return FullSync(api: api, store: store, now: { now })
    }

    private func index(of store: BackupStore) async throws -> [StoredAsset] {
        try await store.assets(cloudIds: ["cloud:1", "cloud:2"], localIds: [])
    }

    @Test("The first sync runs even when lookups have filled some of the index")
    func firstSync() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([old])
        api.answer(.success([new]))

        try await fullSync(store).runIfDue(every: 7)

        #expect(try await index(of: store) == [new])
        #expect(try await BackupStore(folder: folder).lastFullSync() == start)
    }

    @Test("It runs again once the days have passed, or when the clock was set back", arguments: [
        (6, 7, false), (6.99, 7, false), (7, 7, true), (-1, 7, true), (6, 5, true),
    ] as [(Double, Int, Bool)])
    func whenItsDue(days: Double, interval: Int, runs: Bool) async throws {
        let store = try await syncedStore()
        api.answer(.success([new]))

        try await fullSync(store, daysLater: days).runIfDue(every: interval)

        #expect(api.calls == (runs ? 1 : 0))
        #expect(try await index(of: store) == (runs ? [new] : [old]))
        #expect(try await store.lastFullSync() == (runs ? start.addingTimeInterval(days * Self.day) : start))
    }

    @Test("A failed download keeps the old index and date, and the next backup tries again")
    func failedDownload() async throws {
        let store = try await syncedStore()
        api.answer(.failure(APIError.unreachable))

        try await fullSync(store, daysLater: 8).runIfDue(every: 7)

        #expect(try await index(of: store) == [old])
        #expect(try await store.lastFullSync() == start)
        try await fullSync(store, daysLater: 8).runIfDue(every: 7)
        #expect(api.calls == 2)
    }

    @Test("A failed save keeps the old index and date")
    func failedSave() async throws {
        let store = try await syncedStore()
        try SQLiteDatabase(file: databaseFile).run(
            "CREATE TRIGGER fail BEFORE UPDATE ON full_sync BEGIN SELECT RAISE(ABORT, 'disk full'); END"
        )
        api.answer(.success([new]))

        try await fullSync(store, daysLater: 8).runIfDue(every: 7)

        #expect(try await index(of: store) == [old])
        #expect(try await store.lastFullSync() == start)
    }

    @Test("A first sync that fails throws, so the backup waits")
    func failedFirstSync() async throws {
        let store = try BackupStore(folder: folder)
        api.answer(.failure(APIError.unreachable))

        let sync = fullSync(store)
        await #expect(throws: APIError.unreachable) { try await sync.runIfDue(every: 7) }

        #expect(try await store.lastFullSync() == nil)
    }

    @Test("A failed save that leaves no index throws, so the backup waits")
    func failedSaveWithoutAnIndex() async throws {
        let store = try await syncedStore()
        api.answer(.success([new])) { [databaseFile] in
            let database = try SQLiteDatabase(file: databaseFile)
            try database.run("UPDATE full_sync SET finished_at = NULL")
            try database.run("CREATE TRIGGER fail BEFORE INSERT ON stored_assets BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        }

        let sync = fullSync(store, daysLater: 8)
        await #expect(throws: SQLiteError.self) { try await sync.runIfDue(every: 7) }
    }

    @Test("A sync starts a damaged file over, even when opening it didn't find the damage")
    func damagedFile() async throws {
        _ = try await syncedStore()
        let size = try Data(contentsOf: databaseFile).count
        try (Data(contentsOf: databaseFile).prefix(4096) + Data(repeating: 7, count: size - 4096)).write(to: databaseFile)
        let store = try BackupStore(folder: folder)
        try FileManager.default.createDirectory(at: store.exports, withIntermediateDirectories: true)
        api.answer(.success([new]))

        try await fullSync(store, daysLater: 1).runIfDue(every: 7)

        #expect(!FileManager.default.fileExists(atPath: store.exports.path(percentEncoded: false)))
        let reopened = try BackupStore(folder: folder)
        #expect(try await index(of: reopened) == [new])
        #expect(try await reopened.lastFullSync() == start.addingTimeInterval(Self.day))
    }

    @Test("A sync canceled during the download throws and saves nothing")
    func canceled() async throws {
        let store = try await syncedStore()
        api.answer(.success([new])) { withUnsafeCurrentTask { $0?.cancel() } }

        let sync = fullSync(store, daysLater: 8)
        let backup = Task { try await sync.runIfDue(every: 7) }
        await #expect(throws: CancellationError.self) { try await backup.value }

        #expect(try await index(of: store) == [old])
        #expect(try await store.lastFullSync() == start)
    }
}

private final class FakeAssetAPI: AssetAPI {
    private struct State {
        var list: Result<[StoredAsset], any Error> = .success([])
        var beforeAnswering: @Sendable () throws -> Void = {}
        var calls = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var calls: Int { state.withLock { $0.calls } }

    func answer(_ list: Result<[StoredAsset], any Error>, first beforeAnswering: @escaping @Sendable () throws -> Void = {}) {
        state.withLock { ($0.list, $0.beforeAnswering) = (list, beforeAnswering) }
    }

    func allAssets() async throws -> [StoredAsset] {
        let answer = state.withLock {
            $0.calls += 1
            return $0
        }
        try answer.beforeAnswering()
        return try answer.list.get()
    }

    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset] { throw APIError.unreachable }
    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset { throw APIError.unreachable }
}
