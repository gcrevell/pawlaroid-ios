import Photos

/// A class so SwiftUI compares references, not every photo.
final class GridPhotos: Sendable {
    /// Stays the same for as long as the photos and their sections do.
    let id: UUID
    let sections: [PhotoSection]
    let timeline: Timeline
    private let photos: [LibraryPhoto]
    let assets: PHFetchResult<PHAsset>

    init(_ photos: [LibraryPhoto], assets: PHFetchResult<PHAsset>, after last: GridPhotos?, today: Date = .now) {
        let sections = PhotoSections.group(photos.map(\.takenAt), today: today, calendar: .current)
        id = last.flatMap { $0.photos == photos && $0.sections == sections ? $0.id : nil } ?? UUID()
        self.sections = sections
        timeline = Timeline(photos.map { Timeline.Photo(date: $0.takenAt, status: .waiting) }, calendar: .current)
        self.photos = photos
        self.assets = assets
    }

    /// Shows the photos now and after each change to the library, until the task is canceled.
    @concurrent static func follow(for settings: BackupSettings?, show: @MainActor (GridPhotos) -> Void) async {
        let changes = libraryChanges()
        var photos = fetch(for: settings, after: nil)
        await show(photos)
        // PHChange's details can miss a photo that was just unhidden, and keep one that was just hidden.
        for await _ in changes {
            photos = fetch(for: settings, after: photos)
            await show(photos)
        }
    }

    private static func fetch(for settings: BackupSettings?, after last: GridPhotos?) -> GridPhotos {
        let photos = DevicePhotoLibrary().photos(for: settings)
        return GridPhotos(Array(photos), assets: photos.assets, after: last)
    }

    var count: Int { photos.count }

    func asset(at indexPath: IndexPath) -> PHAsset? {
        guard sections.indices.contains(indexPath.section) else { return nil }
        let photos = sections[indexPath.section].photos
        return indexPath.item < photos.count ? assets[photos.lowerBound + indexPath.item] : nil
    }

    func indexPath(of asset: PHAsset) -> IndexPath? { indexPath(of: assets.index(of: asset)) }

    func indexPath(of photo: Int) -> IndexPath? {
        guard let section = sections.firstIndex(where: { $0.photos.contains(photo) }) else { return nil }
        return IndexPath(item: photo - sections[section].photos.lowerBound, section: section)
    }

    private static func libraryChanges() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observer = LibraryObserver(changes: continuation)
            PHPhotoLibrary.shared().register(observer)
            continuation.onTermination = { _ in PHPhotoLibrary.shared().unregisterChangeObserver(observer) }
        }
    }
}

private final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver, Sendable {
    private let changes: AsyncStream<Void>.Continuation

    init(changes: AsyncStream<Void>.Continuation) { self.changes = changes }

    func photoLibraryDidChange(_ change: PHChange) { changes.yield() }
}
