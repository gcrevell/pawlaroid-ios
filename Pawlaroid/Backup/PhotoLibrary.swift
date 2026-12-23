import Photos

protocol PhotoLibrary: Sendable {
    associatedtype FetchedPhotos: RandomAccessCollection<LibraryPhoto> & Sendable

    /// The newest comes first, and photos with no date last. Without settings, hidden photos and extra burst frames are left out.
    func photos(for settings: BackupSettings?) -> FetchedPhotos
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
