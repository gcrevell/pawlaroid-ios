import Foundation

/// Goes through the library once, and queues what the server doesn't have.
struct BackupPass: Sendable {
    let library: any PhotoLibrary
    let exporter: any PhotoExporter
    let api: any AssetAPI & SettingsAPI
    let store: BackupStore
    let uploads: UploadSession
    /// It stops preparing photos while this much waits to upload, so that exports don't fill the phone.
    var maxWaiting = (files: 100, bytes: 2_000_000_000)
    private var endsWhenFull = false

    private struct Full: Error {}

    /// For when iOS gives the app only a few seconds. It ends at a limit instead of waiting.
    var shortened: BackupPass {
        var pass = self
        pass.maxWaiting.files = 10
        pass.endsWhenFull = true
        return pass
    }

    /// Skips a photo that fails, which the next backup finds again. Throws when the others would fail too.
    @concurrent func run() async throws {
        try await deleteUnusedExports()
        try await uploads.resume()
        let settings = try await api.settings()
        try await FullSync(api: api, store: store).runIfDue(every: settings.fullSyncDays)
        let preparePhoto = PreparePhoto(exporter: exporter, api: api, store: store)
        let backUp = { @Sendable (photos: [KnownPhoto]) in
            for photo in photos {
                try await waitForRoom()
                guard let asset = library.asset(photo.localId) else { continue }
                do {
                    let outcome = try await preparePhoto.run(asset, cloudId: photo.cloudId, rules: BackupRules(settings: settings))
                    if outcome == .queued { try await uploads.start() }
                } catch where !endsBackup(error) {}
            }
        }
        do {
            try await ChangeFinder(library: library, api: api, store: store).find(settings, found: backUp)
        } catch is Full {}
    }

    /// An export is left behind when the app is closed before its file is queued.
    private func deleteUnusedExports() async throws {
        let exports = try? FileManager.default.contentsOfDirectory(atPath: store.exports.path(percentEncoded: false))
        exporter.delete(Set(exports ?? []).subtracting(try await store.waitingExports().keys))
    }

    private func waitForRoom() async throws {
        var changes = await store.changes().makeAsyncIterator()
        while true {
            try Task.checkCancellation()
            let sizes = try await store.waitingExports().values
            if sizes.count < maxWaiting.files, sizes.reduce(0, +) < maxWaiting.bytes { return }
            if endsWhenFull { throw Full() }
            _ = await changes.next()
        }
    }

    private func endsBackup(_ error: any Error) -> Bool {
        switch error {
        case APIError.unauthorized, is SQLiteError, CocoaError.fileWriteOutOfSpace: true
        case let error as APIError: error.isLostServer
        default: Task.isCancelled
        }
    }
}
