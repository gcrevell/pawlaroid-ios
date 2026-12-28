import Foundation
import Synchronization

/// How the whole backup is going. It counts photos, not files.
struct BackupStatus: Equatable, Sendable {
    enum State: Sendable {
        case outOfSpace, notReachable, waiting, backingUp, backedUp
    }

    let counts: [PhotoStatus: Int]
    let finishedAt: Date?

    subscript(status: PhotoStatus) -> Int { counts[status, default: 0] }

    /// Leaves out the skipped ones.
    var total: Int { counts.values.reduce(0, +) - self[.skipped] }

    func state(after problem: Backup.Problem?, isRunning: Bool) -> State {
        let isWaiting = self[.queued] + self[.uploading] > 0
        return switch problem {
        case .outOfSpace: .outOfSpace
        case .notReachable where isWaiting: .notReachable
        case _ where !isWaiting: .backedUp
        default: isRunning || self[.uploading] > 0 ? .backingUp : .waiting
        }
    }
}

extension BackupStatus {
    /// Follows every photo the settings have in the library now.
    @concurrent static func follow(
        settings: BackupSettings?, store: BackupStore, library: any PhotoLibrary, show: @MainActor (BackupStatus) -> Void
    ) async {
        await follow(library.photos(for: settings).map(\.self), settings: settings, store: store, library: library, show: show)
    }

    /// Shows the status now and after changes to the queue or the index, until the task is canceled.
    @concurrent static func follow(
        _ photos: [LibraryPhoto], settings: BackupSettings?, store: BackupStore, library: any PhotoLibrary = DevicePhotoLibrary(),
        show: @MainActor (BackupStatus) -> Void
    ) async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let changes = await store.changes()
        // Nil when any photo may have changed.
        let changed = Mutex<Set<String>?>(nil)
        async let _: Void = {
            for await localId in changes {
                changed.withLock { if let localId { $0?.insert(localId) } else { $0 = nil } }
                wake.yield()
            }
        }()

        let byLocalId = Dictionary(photos.map { ($0.localId, $0) }) { first, _ in first }
        var statuses: [String: PhotoStatus] = [:]
        wake.yield()
        for await _ in wakes {
            let localIds = changed.withLock { localIds in
                defer { localIds = [] }
                return localIds
            }
            let time = await ContinuousClock().measure {
                do {
                    let found = try await Self.statuses(
                        of: localIds?.compactMap { byLocalId[$0] } ?? photos, settings: settings, store: store, library: library)
                    if let localIds { for localId in localIds { statuses[localId] = found[localId] } } else { statuses = found }
                    let finishedAt = try await store.lastBackup()
                    await show(BackupStatus(counts: statuses.values.reduce(into: [:]) { $0[$1, default: 0] += 1 }, finishedAt: finishedAt))
                } catch {
                    changed.withLock { $0 = nil }
                }
            }
            try? await Task.sleep(for: max(.milliseconds(300), time))
        }
    }

    /// The same statuses as the badges, from what the last backups remembered, because asking PhotoKit about a whole library takes minutes.
    /// Until the settings load, it leaves out photos they could skip.
    private static func statuses(
        of photos: [LibraryPhoto], settings: BackupSettings?, store: BackupStore, library: any PhotoLibrary
    ) async throws -> [String: PhotoStatus] {
        var statuses: [String: PhotoStatus] = [:]
        var unknown: [(photo: LibraryPhoto, isChanged: Bool)] = []
        for start in stride(from: 0, to: photos.count, by: 1000) {
            try Task.checkCancellation()
            let batch = photos[start...].prefix(1000), localIds = batch.map(\.localId)
            let uploads = try await store.uploadStates(localIds: localIds), known = try await store.knownPhotos(localIds: localIds)
            let stored = StoredAssets(try await store.assets(cloudIds: known.values.compactMap(\.cloudId), localIds: localIds))
            for photo in batch {
                let localId = photo.localId, last = known[localId]
                guard uploads[localId] != nil || last.map({ $0.modifiedAt == photo.modifiedAt }) == true else {
                    unknown.append((photo, last != nil))
                    continue
                }
                let asset = stored[localId, last?.cloudId]
                statuses[localId] = PhotoStatus(
                    of: photo, upload: uploads[localId], stored: asset, settings: settings, availableTypes: last?.fileTypes ?? []
                ) ?? (asset?.isCurrent(for: photo.modifiedAt) == true ? .uploaded : .queued)
            }
        }
        if unknown.isEmpty { return statuses }

        let rules = BackupRules(settings: settings ?? BackupSettings(sections: []))
        let stored = Set(try await store.storedIds().map(\.localId))
        var unchecked: [String] = []
        for (photo, isChanged) in unknown {
            let localId = photo.localId, isSkipped = rules.settingSkipping(photo) != nil
            if stored.contains(localId), isSkipped || !isChanged {
                statuses[localId] = .uploaded
            } else if isSkipped {
                statuses[localId] = .skipped
            } else if settings != nil || !photo.canBeSkipped {
                statuses[localId] = .queued
                unchecked.append(localId)
            }
        }
        // A photo with no files to back up is never remembered, and would count as queued forever.
        if unchecked.count <= 50 {
            for (localId, types) in library.fileTypes(of: unchecked) where rules.storedTypes(from: types).isEmpty { statuses[localId] = .skipped }
        }
        return statuses
    }
}

private extension LibraryPhoto {
    var canBeSkipped: Bool { mediaType == .video || mediaSubtypes.contains(.photoScreenshot) }
}
