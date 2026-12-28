import Photos

/// What PhotoKit said about a photo. It's kept because asking about a whole library takes minutes.
struct KnownPhoto: Equatable, Sendable {
    let localId: String
    let cloudId: String?
    /// The answer is out of date once the photo has another date.
    let modifiedAt: Date?
    let fileTypes: Set<PHAssetResourceType>

    func without(_ type: PHAssetResourceType) -> KnownPhoto {
        KnownPhoto(localId: localId, cloudId: cloudId, modifiedAt: modifiedAt, fileTypes: fileTypes.subtracting([type]))
    }
}
