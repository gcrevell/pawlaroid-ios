import Photos

struct ChangeFinder: Sendable {
    let library: any PhotoLibrary
    let api: any AssetAPI
    let store: BackupStore
    var batchSize = 500

    /// Hands over the photos with something to upload, newest first and a batch at a time, so a backup can start on them
    /// before the whole library is compared. When it throws, the photos it handed over still count.
    @concurrent func find(_ settings: BackupSettings, found: @Sendable ([KnownPhoto]) async throws -> Void) async throws {
        let rules = BackupRules(settings: settings)
        let photos = library.photos(for: settings).filter { rules.settingSkipping($0) == nil }
        for start in stride(from: 0, to: photos.count, by: batchSize) {
            try Task.checkCancellation()
            let changed = try await changes(in: Array(photos[start...].prefix(batchSize)), rules)
            if !changed.isEmpty { try await found(changed) }
        }
    }

    private func changes(in photos: [LibraryPhoto], _ rules: BackupRules) async throws -> [KnownPhoto] {
        let before = try await store.knownPhotos(localIds: photos.map(\.localId))
        let known = try await lookUp(photos, before)
        let localIds = known.map(\.localId)
        let uploads = try await store.uploads(localIds: localIds)
        let cutOff = try await store.cutOffPhotos(localIds: localIds)
        func changed(_ photos: [KnownPhoto], since stored: [StoredAsset]) -> [KnownPhoto] {
            let stored = StoredAssets(stored)
            return photos.filter { photo in
                let files = rules.storedTypes(from: photo.fileTypes)
                let uploads = uploads[photo.localId] ?? []
                let failed = uploads.filter { $0.state == .failed }
                let isTooLarge = failed.contains { files.contains($0.file.type) && $0.file.size > rules.settings.maxFileSizeBytes }
                if isTooLarge, before[photo.localId]?.modifiedAt == photo.modifiedAt { return false }
                // The server gives an edit it's still missing the same type and date as the last one, so only the phone knows about it.
                if cutOff.contains(photo.localId) || !failed.isEmpty { return true }
                guard !files.isEmpty else { return false }
                guard let asset = stored[photo.localId, photo.cloudId], asset.isCurrent(for: photo.modifiedAt) else { return true }
                // Without its new cloud ID, another device wouldn't find it and would upload it again.
                if asset.cloudId != photo.cloudId { return true }
                let waiting = uploads.filter { $0.state != .uploaded }
                return !files.isSubset(of: asset.files.map(\.type) + waiting.map(\.file.type))
            }
        }

        let unsure = changed(known, since: try await store.assets(cloudIds: known.compactMap(\.cloudId), localIds: localIds))
        if unsure.isEmpty { return [] }
        let answer = try await api.lookup(cloudIds: unsure.compactMap(\.cloudId), localIds: unsure.filter { $0.cloudId == nil }.map(\.localId))
        if !answer.isEmpty { try await store.update(answer) }
        return changed(unsure, since: answer)
    }

    /// Asks PhotoKit only about new and changed photos, and those with no cloud ID, which get one when iCloud Photos is turned on.
    /// Leaves out a photo whose cloud ID lookup failed.
    private func lookUp(_ photos: [LibraryPhoto], _ before: [String: KnownPhoto]) async throws -> [KnownPhoto] {
        let localIds = photos.map(\.localId)
        let changed = photos.filter { photo in before[photo.localId].map { $0.modifiedAt != photo.modifiedAt } ?? true }
        let fileTypes = library.fileTypes(of: changed.map(\.localId))
        let changedIds = Set(changed.map(\.localId))
        let cloudIds = try await library.cloudIds(of: localIds.filter { before[$0]?.cloudId == nil })
        let known = photos.compactMap { photo -> KnownPhoto? in
            let localId = photo.localId, last = before[localId]
            guard let cloudId = last?.cloudId.map(Optional.some) ?? cloudIds[localId],
                  let fileTypes = changedIds.contains(localId) ? fileTypes[localId] : last?.fileTypes
            else { return nil }
            return KnownPhoto(localId: localId, cloudId: cloudId, modifiedAt: photo.modifiedAt, fileTypes: fileTypes)
        }
        // A photo that's still being processed can have no file to back up yet.
        try await store.remember(known.filter { before[$0.localId] != $0 && $0.fileTypes.contains { AssetDescription.FileType($0) != nil } })
        return known
    }
}
