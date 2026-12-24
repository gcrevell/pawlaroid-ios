import Photos

struct GridPhotos: Sendable {
    let id = UUID()
    let sections: [PhotoSection]
    private let assets: PHFetchResult<PHAsset>

    @concurrent static func load(for settings: BackupSettings?) async -> GridPhotos {
        let photos = DevicePhotoLibrary().photos(for: settings)
        let sections = PhotoSections.group(photos.map(\.takenAt), today: .now, calendar: .current)
        return GridPhotos(sections: sections, assets: photos.assets)
    }

    func asset(at indexPath: IndexPath) -> PHAsset? {
        guard sections.indices.contains(indexPath.section) else { return nil }
        let photos = sections[indexPath.section].photos
        return indexPath.item < photos.count ? assets[photos.lowerBound + indexPath.item] : nil
    }
}
