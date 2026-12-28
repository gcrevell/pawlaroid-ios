import Photos

/// The statuses behind the badges on screen. A photo off the screen is looked up when it comes back.
@MainActor
final class PhotoStatuses {
    var cells: () -> [PhotoCell] = { [] }
    private var known: [String: PhotoStatus] = [:]
    private var upToDate: Set<String> = []
    /// The files of each photo that's uploading, until the queue changes.
    private var uploads: [String: [Upload]] = [:]
    private var progress: UploadProgress?
    private var wake: AsyncStream<Void>.Continuation?
    /// Nil for a photo that has none or whose lookup failed. Those are asked for again the next time.
    private var cloudIds: [String: String?] = [:]
    private var latest: (lookup: PhotoStatusLookup, settings: BackupSettings?)?

    /// The last known one, which can be out of date for a moment.
    subscript(photo: PHAsset) -> PhotoStatus? { known[photo.localIdentifier] }

    func show(on cell: PhotoCell) {
        guard let localId = cell.photo?.localIdentifier else { return }
        if let uploads = uploads[localId], let progress { cell.percent = progress.percent(of: uploads) }
        cell.status = known[localId]
    }

    /// Follows the queue, the index, the settings and the bytes sent until the task is canceled.
    func follow(_ lookup: PhotoStatusLookup, settings: BackupSettings?, progress: UploadProgress) async {
        self.progress = progress
        latest = (lookup, settings)
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.wake = wake
        let changes = await lookup.store.changes()
        async let _ = lookAgain(after: changes)
        async let _ = showProgress(progress)
        lookAgain()
        for await _ in wakes where !Task.isCancelled {
            let photos = cells().compactMap(\.photo).filter { !upToDate.contains($0.localIdentifier) }
            if !photos.isEmpty {
                upToDate.formUnion(photos.map(\.localIdentifier))
                let statuses = (try? await lookup.statuses(of: photos, settings: settings)) ?? [:]
                let uploading = statuses.filter { $0.value == .uploading }.map(\.key)
                let uploads = uploading.isEmpty ? [:] : (try? await lookup.store.uploads(localIds: uploading)) ?? [:]
                if Task.isCancelled { return }
                for localId in photos.map(\.localIdentifier) {
                    // One whose lookup failed keeps its last status, and waits for the next wake to try again.
                    if let status = statuses[localId] { known[localId] = status } else { upToDate.remove(localId) }
                    self.uploads[localId] = uploads[localId]
                }
                cells().forEach(show)
            }
            // A busy queue changes far more often than anyone can see.
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Shows what the local IDs tell first, then more after each chunk of cloud IDs. PhotoKit can take minutes to find them the first time.
    func followTimeline(of photos: () -> GridPhotos?, show: (Timeline) -> Void) async {
        cloudIds = cloudIds.filter { $0.value != nil }
        while let shown = photos() {
            guard let latest else { return show(shown.timeline) }
            let answer = try? await latest.lookup.timeline(of: shown.photos, settings: latest.settings, knownCloudIds: cloudIds)
            guard let (timeline, unknown) = answer, !Task.isCancelled else { return }
            show(timeline)
            if unknown.isEmpty, photos() === shown { return }
            let chunk = Array(unknown.prefix(500))
            guard let found = try? await latest.lookup.cloudIds(chunk) else { return }
            for localId in chunk { cloudIds.updateValue(found[localId] ?? nil, forKey: localId) }
            if Task.isCancelled { return }
        }
    }

    func lookUpNewCells() { wake?.yield() }

    func lookAgain() {
        upToDate = []
        uploads = [:]
        wake?.yield()
    }

    private func lookAgain(after changes: AsyncStream<String?>) async {
        for await localId in changes {
            if let localId {
                upToDate.remove(localId)
                uploads[localId] = nil
                wake?.yield()
            } else {
                lookAgain()
            }
        }
    }

    private func showProgress(_ progress: UploadProgress) async {
        for await _ in Observations({ _ = progress.sent }) {
            cells().forEach(show)
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
