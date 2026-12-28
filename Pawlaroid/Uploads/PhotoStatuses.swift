import Photos

/// The statuses behind the badges on screen. A photo off the screen is looked up when it comes back.
@MainActor
final class PhotoStatuses {
    var cells: () -> [PhotoCell] = { [] }
    private var known: [String: PhotoStatus] = [:]
    private var upToDate: Set<String> = []
    private var wake: AsyncStream<Void>.Continuation?

    /// The last known one, which can be out of date for a moment.
    subscript(photo: PHAsset) -> PhotoStatus? { known[photo.localIdentifier] }

    /// Follows the queue, the index and the settings until the task is canceled.
    func follow(_ lookup: PhotoStatusLookup, settings: BackupSettings?) async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.wake = wake
        let changes = await lookup.store.changes()
        async let _ = lookAgain(after: changes)
        lookAgain()
        for await _ in wakes where !Task.isCancelled {
            let photos = cells().compactMap(\.photo).filter { !upToDate.contains($0.localIdentifier) }
            if !photos.isEmpty {
                upToDate.formUnion(photos.map(\.localIdentifier))
                let statuses = (try? await lookup.statuses(of: photos, settings: settings)) ?? [:]
                if Task.isCancelled { return }
                for localId in photos.map(\.localIdentifier) {
                    // One whose lookup failed keeps its last status, and waits for the next wake to try again.
                    if let status = statuses[localId] { known[localId] = status } else { upToDate.remove(localId) }
                }
                for cell in cells() { cell.status = cell.photo.flatMap { self[$0] } }
            }
            // A busy queue changes far more often than anyone can see.
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func lookUpNewCells() { wake?.yield() }

    func lookAgain() {
        upToDate = []
        wake?.yield()
    }

    private func lookAgain(after changes: AsyncStream<String?>) async {
        for await localId in changes {
            if let localId { upToDate.remove(localId) } else { upToDate = [] }
            wake?.yield()
        }
    }
}
