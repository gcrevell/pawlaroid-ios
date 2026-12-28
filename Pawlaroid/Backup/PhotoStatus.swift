import Photos

enum PhotoStatus: CaseIterable, Sendable {
    case queued, uploading, uploaded, failed, skipped

    /// The queue decides first, then the index, then the settings. It's nil when they can't tell, like before the settings load.
    init?(
        of photo: LibraryPhoto, upload: Upload.State?, stored: StoredAsset?, settings: BackupSettings?,
        availableTypes: @autoclosure () -> Set<PHAssetResourceType>
    ) {
        switch upload {
        case .failed: self = .failed
        case .uploading: self = .uploading
        case .queued: self = .queued
        case .uploaded where stored == nil: self = .uploaded
        case .uploaded, nil:
            // With no settings, the rules ask for every file a photo has, so one with all of those is stored whatever they say.
            let rules = BackupRules(settings: settings ?? BackupSettings(sections: []))
            let files = Set(rules.fileTypes(from: availableTypes()).compactMap(AssetDescription.FileType.init).map(\.rawValue))
            // A photo the settings skip isn't backed up again, so its date can move on.
            let isSkipped = rules.settingSkipping(photo) != nil
            if let stored, isSkipped || stored.isCurrent(for: photo), !files.isEmpty, files.isSubset(of: stored.files.map(\.type)) {
                self = .uploaded
            } else if settings == nil {
                return nil
            } else {
                self = files.isEmpty || isSkipped ? .skipped : .queued
            }
        }
    }
}

struct PhotoStatusLookup: Sendable {
    let store: BackupStore
    var cloudIds: @Sendable ([String]) -> [String: String?] = Self.cloudIds
    var availableTypes: @Sendable (PHAsset) -> Set<PHAssetResourceType> = { Set(PHAssetResource.assetResources(for: $0).map(\.type)) }

    /// By local ID, and nil until the settings load for a photo they decide. Leaves out a photo whose lookup failed.
    @concurrent func statuses(of photos: [PHAsset], settings: BackupSettings?) async throws -> [String: PhotoStatus?] {
        let uploads = try await store.uploadStates(localIds: photos.map(\.localIdentifier))
        let settled = photos.map(\.localIdentifier).filter { [nil, .uploaded].contains(uploads[$0]) }
        let cloudIds = settled.isEmpty ? [:] : cloudIds(settled)
        let stored = try await store.assets(cloudIds: cloudIds.values.compactMap(\.self), localIds: settled)

        var statuses: [String: PhotoStatus?] = [:]
        for photo in photos {
            let localId = photo.localIdentifier, upload = uploads[localId], cloudId = cloudIds[localId]
            if cloudId == nil, settled.contains(localId) { continue }
            let match = stored.first { $0.cloudId != nil && $0.cloudId == cloudId } ?? stored.first { $0.cloudId == nil && $0.localId == localId }
            statuses[localId] = .some(PhotoStatus(
                of: LibraryPhoto(photo), upload: upload, stored: match, settings: settings, availableTypes: availableTypes(photo)))
        }
        return statuses
    }

    /// Nil for a photo that has no cloud ID. Leaves out a photo whose lookup failed.
    private static func cloudIds(of localIds: [String]) -> [String: String?] {
        PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: localIds).compactMapValues { result in
            switch result {
            case .success(let id): .some(id.archivalStringValue)
            case .failure(PHPhotosError.identifierNotFound): .some(nil)
            case .failure: nil
            }
        }
    }
}

private extension StoredAsset {
    /// The server keeps milliseconds.
    func isCurrent(for photo: LibraryPhoto) -> Bool {
        guard let stored = modifiedAt, let modified = photo.modifiedAt else { return modifiedAt == photo.modifiedAt }
        return abs(stored.timeIntervalSince(modified)) < 0.001
    }
}
