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
