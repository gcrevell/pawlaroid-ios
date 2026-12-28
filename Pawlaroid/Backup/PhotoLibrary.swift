import Photos

protocol PhotoLibrary: Sendable {
    associatedtype FetchedPhotos: RandomAccessCollection<LibraryPhoto> & Sendable

    /// The newest comes first, and photos with no date last. Without settings, hidden photos and extra burst frames are left out.
    func photos(for settings: BackupSettings?) -> FetchedPhotos

    /// PhotoKit's own answer for each photo. Use `cloudIds(of:)`, since asking for many at once can take minutes.
    func cloudIdMappings(of localIds: [String]) -> [String: Result<String, any Error>]

    /// Leaves out photos that aren't in the library anymore.
    func fileTypes(of localIds: [String]) -> [String: Set<PHAssetResourceType>]

    /// Nil once the photo is deleted.
    func asset(_ localId: String) -> PHAsset?
}

extension PhotoLibrary {
    /// Nil for a photo that has no cloud ID, which the server knows by its local ID. Leaves out a photo whose lookup failed,
    /// because backing it up without its cloud ID would make a duplicate.
    @concurrent func cloudIds(of localIds: [String], batchSize: Int = 500) async throws -> [String: String?] {
        var cloudIds: [String: String?] = [:]
        for start in stride(from: 0, to: localIds.count, by: batchSize) {
            try Task.checkCancellation()
            for (localId, mapping) in cloudIdMappings(of: Array(localIds[start...].prefix(batchSize))) {
                switch mapping {
                case .success(let cloudId): cloudIds[localId] = .some(cloudId)
                case .failure(PHPhotosError.identifierNotFound): cloudIds[localId] = .some(nil)
                case .failure: break
                }
            }
        }
        return cloudIds
    }
}

struct LibraryPhoto: Equatable, Sendable {
    let localId: String
    let mediaType: PHAssetMediaType
    let mediaSubtypes: PHAssetMediaSubtype
    let takenAt: Date?
    let modifiedAt: Date?
}

struct DevicePhotoLibrary: PhotoLibrary {
    /// Loads each photo only when it's read, since a library can have tens of thousands.
    struct FetchedPhotos: RandomAccessCollection, Sendable {
        let assets: PHFetchResult<PHAsset>

        var startIndex: Int { 0 }
        var endIndex: Int { assets.count }

        subscript(position: Int) -> LibraryPhoto { LibraryPhoto(assets[position]) }
    }

    func photos(for settings: BackupSettings?) -> FetchedPhotos {
        FetchedPhotos(assets: PHAsset.fetchAssets(with: Self.options(for: settings)))
    }

    func cloudIdMappings(of localIds: [String]) -> [String: Result<String, any Error>] {
        PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: localIds).mapValues { $0.map(\.archivalStringValue) }
    }

    func fileTypes(of localIds: [String]) -> [String: Set<PHAssetResourceType>] {
        var types: [String: Set<PHAssetResourceType>] = [:]
        assets(localIds).enumerateObjects { photo, _, _ in
            types[photo.localIdentifier] = Set(PHAssetResource.assetResources(for: photo).map(\.type))
        }
        return types
    }

    func asset(_ localId: String) -> PHAsset? { assets([localId]).firstObject }

    /// Without settings to go by, the options take every photo.
    private func assets(_ localIds: [String]) -> PHFetchResult<PHAsset> {
        PHAsset.fetchAssets(withLocalIdentifiers: localIds, options: Self.options(for: BackupSettings(sections: [])))
    }

    static func options(for settings: BackupSettings?) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = settings?.hiddenPhotos ?? false
        options.includeAllBurstAssets = settings?.allBurstFrames ?? false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }
}

extension LibraryPhoto {
    init(_ asset: PHAsset) {
        localId = asset.localIdentifier
        mediaType = asset.mediaType
        mediaSubtypes = asset.mediaSubtypes
        takenAt = asset.creationDate
        modifiedAt = asset.modificationDate
    }
}
