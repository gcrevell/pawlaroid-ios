import CoreLocation
import Photos

protocol PhotoExporter: Sendable {
    func export(_ asset: PHAsset, rules: BackupRules) async throws -> [ExportedFile]
    func delete(_ exports: some Sequence<String>)
}

extension AssetExporter: PhotoExporter {}

struct PreparePhoto: Sendable {
    enum Outcome: Sendable {
        case queued
        /// The server already has every file.
        case stored
        /// A picture or video is empty or over the server's size limit, so the whole photo is marked failed.
        case failed
        /// The settings leave out every file the photo has.
        case nothingToBackUp
    }

    let exporter: any PhotoExporter
    let api: any AssetAPI
    let store: BackupStore

    /// Leaves the photo for the next backup when it throws. `ExportError.lostConnection` can last for one photo, so the others are still worth trying.
    func run(_ asset: PHAsset, cloudId: String?, rules: BackupRules) async throws -> Outcome {
        let localId = asset.localIdentifier
        let exported = try await exporter.export(asset, rules: rules)
        var unneeded = Set(exported.map(\.export))
        defer { exporter.delete(unneeded) }

        let files = exported.filter { $0.description.size > 0 || $0.description.type != .adjustmentData }
        if files.count < exported.count, let known = try await store.knownPhotos(localIds: [localId])[localId] {
            // The server never gets the empty file, so waiting for it would have the photo exported at every backup.
            try await store.remember([known.without(.adjustmentData)])
        }
        if files.isEmpty {
            unneeded.formUnion(try await store.add([], for: localId))
            return .nothingToBackUp
        }

        let photo = AssetDescription(asset, cloudId: cloudId, files: files.map(\.description))
        let file = { Upload.File($0, takenAt: photo.takenAt, modifiedAt: asset.modificationDate, assetId: $1) }
        try await store.startDescribing(localId)
        let answer: DeclaredAsset?
        do {
            answer = photo.files.contains { $0.size == 0 } ? nil : try await api.declare(photo)
        } catch APIError.rejected(_, _, code: "file_too_large") {
            answer = nil
        }
        guard let declared = answer else {
            exporter.delete(unneeded)
            unneeded = try await store.add(files.map { file($0, nil) }, for: localId, as: .failed)
            return .failed
        }
        try Task.checkCancellation()

        let isMissing = { (file: AssetDescription.File) in declared.missing.contains(.init(type: file.type, sha256: file.sha256)) }
        let missing = files.filter { isMissing($0.description) }
        let replaced = try await store.add(
            missing.map { file($0, declared.id) },
            for: localId,
            indexing: StoredAsset(
                id: declared.id, cloudId: cloudId, localId: localId, modifiedAt: photo.modifiedAt,
                files: photo.files.filter { !isMissing($0) }.map { .init(type: $0.type.rawValue, sha256: $0.sha256, isNewest: true) }
            )
        )
        unneeded = unneeded.subtracting(missing.map(\.export)).union(replaced)
        return missing.isEmpty ? .stored : .queued
    }
}

private extension Upload.File {
    init(_ file: ExportedFile, takenAt: Date?, modifiedAt: Date?, assetId: Int?) {
        self.init(
            takenAt: takenAt, modifiedAt: modifiedAt, assetId: assetId, type: file.description.type.rawValue,
            sha256: file.description.sha256, size: file.description.size, export: file.export
        )
    }
}

private extension AssetDescription {
    /// The server takes years 1 to 9999. A day less at each end leaves room for any time zone.
    static func sendable(_ date: Date?) -> Date? {
        date.flatMap { (-62_135_510_400...253_402_214_400).contains($0.timeIntervalSince1970) ? $0 : nil }
    }

    init(_ asset: PHAsset, cloudId: String?, files: [File]) {
        self.init(
            cloudId: cloudId,
            localId: asset.localIdentifier,
            originalFilename: asset.extendedMetadata.originalFilename ?? files[0].originalFilename,
            mediaType: MediaType(asset.mediaType),
            mediaSubtypes: asset.mediaSubtypes.rawValue,
            burstId: asset.burstIdentifier,
            burstSelection: asset.burstSelectionTypes.rawValue,
            representsBurst: asset.representsBurst,
            takenAt: Self.sendable(asset.creationDate),
            modifiedAt: Self.sendable(asset.modificationDate),
            location: (asset.location?.coordinate).flatMap {
                CLLocationCoordinate2DIsValid($0) ? Location(latitude: $0.latitude, longitude: $0.longitude) : nil
            },
            width: asset.pixelWidth,
            height: asset.pixelHeight,
            durationMs: asset.duration > 0 ? Int(exactly: (asset.duration * 1000).rounded()) : nil,
            favorite: asset.isFavorite,
            hidden: asset.isHidden,
            files: files
        )
    }
}

private extension AssetDescription.MediaType {
    init(_ type: PHAssetMediaType) {
        switch type {
        case .video: self = .video
        case .audio: self = .audio
        default: self = .image
        }
    }
}
