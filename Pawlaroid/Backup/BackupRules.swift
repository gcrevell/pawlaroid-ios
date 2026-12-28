import Photos

struct BackupRules: Sendable {
    let settings: BackupSettings

    /// The setting that leaves the photo out, or nil to back it up.
    func settingSkipping(_ photo: LibraryPhoto) -> SettingKey? {
        switch photo.mediaType {
        case .video where !settings.videos: .videos
        case .video where photo.mediaSubtypes.contains(.videoScreenRecording) && !settings.screenRecordings: .screenRecordings
        case .image where photo.mediaSubtypes.contains(.photoScreenshot) && !settings.screenshots: .screenshots
        default: nil
        }
    }

    /// Which of a photo's files to back up, out of the types it has.
    func fileTypes(from available: Set<PHAssetResourceType>) -> Set<PHAssetResourceType> {
        var types: Set<PHAssetResourceType> = [.photo, .video]
        if settings.livePhotoVideos { types.insert(.pairedVideo) }
        if settings.rawWithJpeg { types.insert(.alternatePhoto) }
        if settings.edits != .original {
            types.formUnion([.fullSizePhoto, .fullSizeVideo, .adjustmentData])
            if settings.livePhotoVideos { types.insert(.fullSizePairedVideo) }
        }
        types.formIntersection(available)
        if settings.edits == .edit {
            if types.contains(.fullSizePhoto) { types.remove(.photo) }
            if types.contains(.fullSizeVideo) { types.remove(.video) }
            if types.contains(.fullSizePairedVideo) { types.remove(.pairedVideo) }
        }
        return types
    }

    /// The same files, by the names the server gives their types.
    func storedTypes(from available: Set<PHAssetResourceType>) -> Set<String> {
        Set(fileTypes(from: available).compactMap(AssetDescription.FileType.init).map(\.rawValue))
    }
}
