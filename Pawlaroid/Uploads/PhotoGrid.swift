import Photos
import SatelliteNebula
import SwiftUI

struct PhotoGrid<Top: View>: UIViewControllerRepresentable {
    let photos: GridPhotos
    let statuses: PhotoStatuses
    @ViewBuilder let top: Top

    func makeUIViewController(context: Context) -> PhotoGridController { PhotoGridController(statuses: statuses) }

    func updateUIViewController(_ controller: PhotoGridController, context: Context) {
        controller.show(photos, top: UIHostingConfiguration { top.fixedSize(horizontal: false, vertical: true) }.margins(.all, 0).minSize(width: 0, height: 0))
    }
}

final class PhotoGridController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    private var photos: GridPhotos? {
        didSet {
            scrubber.photos = photos
            timelineControl.photos = photos
            updateTimeline()
        }
    }
    private let statuses: PhotoStatuses
    private lazy var scrubber = Scrubber(grid: collectionView) { [weak self] in self?.scrubberSpeedChanged() }
    private lazy var timelineControl = TimelineControl(grid: collectionView)
    private var timelineUpdate: Task<Void, Never>?
    private var top: (any UIContentConfiguration)?
    private let images = PHCachingImageManager()
    private var thumbnailSize = CGSize.zero
    /// PhotoKit gives even a cached thumbnail a frame late, so without these a reload would flash.
    private var thumbnailsBeforeReload: [PHAsset: UIImage] = [:]

    init(statuses: PhotoStatuses) {
        self.statuses = statuses
        super.init(collectionViewLayout: PhotoGridLayout.make())
        statuses.cells = { [weak self] in self?.collectionView.visibleCells.compactMap { $0 as? PhotoCell } ?? [] }
    }

    deinit { timelineUpdate?.cancel() }

    required init?(coder: NSCoder) { fatalError("PhotoGridController is only made in code. Call init(statuses:).") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = UIColor(.surfacePage)
        collectionView.allowsSelection = false
        collectionView.contentInset.bottom = 26
        collectionView.topEdgeEffect.isHidden = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.prefetchDataSource = self
        collectionView.register(PhotoCell.self, forCellWithReuseIdentifier: "photo")
        collectionView.register(PhotoHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        collectionView.register(UICollectionViewCell.self, forSupplementaryViewOfKind: PhotoGridLayout.statusCardKind, withReuseIdentifier: "top")
        scrubber.details.frame = view.bounds
        scrubber.details.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrubber.details)
        view.addSubview(scrubber)
        view.addSubview(timelineControl)
        view.accessibilityElements = [timelineControl, collectionView!]
        scrubber.addAction(UIAction { [weak self] _ in self?.updateTimeline() }, for: .touchDown)
    }

    /// The queue changes far more often than the bars need to, so they catch up each time the handle is held.
    private func updateTimeline() {
        guard timelineUpdate == nil, let photos else { return }
        if scrubber.details.timeline == nil { scrubber.details.timeline = photos.timeline }
        timelineUpdate = Task(priority: .utility) { [weak self, statuses] in
            await statuses.followTimeline(of: { self?.photos }) { self?.scrubber.details.timeline = $0 }
            self?.timelineUpdate = nil
        }
    }

    func show(_ photos: GridPhotos, top: some UIContentConfiguration) {
        self.top = top
        if photos.id != self.photos?.id {
            let shown = self.photos
            for case let cell as PhotoCell in collectionView.visibleCells {
                guard let asset = collectionView.indexPath(for: cell).flatMap({ shown?.asset(at: $0) }) else { continue }
                thumbnailsBeforeReload[asset] = cell.thumbnail.image
            }
            images.stopCachingImagesForAllAssets()
            collectionView.reloadData(after: { self.photos = photos }, newIndexPath: { shown?.asset(at: $0).flatMap(photos.indexPath) })
            thumbnailsBeforeReload = [:]
            statuses.lookAgain()
        } else {
            if photos.assets !== self.photos?.assets {
                self.photos = photos
                // A thumbnail can become available without its photo changing. reconfigureItems would snap back a grid that's pulled down.
                configureVisibleCells()
            }
            if let view = collectionView.supplementaryView(forElementKind: PhotoGridLayout.statusCardKind, at: IndexPath(index: 0)) as? UICollectionViewCell {
                view.contentConfiguration = top
                collectionView.collectionViewLayout.invalidateLayout()
            }
        }
        view.setNeedsLayout()
    }

    private func scrubberSpeedChanged() {
        // A cell made ahead of time during a fast drag could come on screen later with no thumbnail.
        collectionView.isPrefetchingEnabled = !scrubber.isFast
        if scrubber.isFast {
            images.stopCachingImagesForAllAssets()
        } else {
            configureVisibleCells()
            statuses.lookUpNewCells()
        }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrubber.follow()
        timelineControl.follow()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        navigationController?.topViewController?.setContentScrollView(collectionView)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scrubber.follow()
        timelineControl.follow()
        guard currentThumbnailSize != thumbnailSize else { return }
        thumbnailSize = currentThumbnailSize
        images.stopCachingImagesForAllAssets()
        collectionView.reconfigureItems(at: collectionView.indexPathsForVisibleItems)
    }

    private var currentThumbnailSize: CGSize {
        let size = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size ?? .zero
        return CGSize(width: size.width * traitCollection.displayScale, height: size.height * traitCollection.displayScale)
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int { photos?.sections.count ?? 0 }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        photos?.sections[section].photos.count ?? 0
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
        if let cell = cell as? PhotoCell { configure(cell, at: indexPath) }
        return cell
    }

    private func configureVisibleCells() {
        for case let cell as PhotoCell in collectionView.visibleCells {
            if let indexPath = collectionView.indexPath(for: cell) { configure(cell, at: indexPath) }
        }
    }

    private func configure(_ cell: PhotoCell, at indexPath: IndexPath) {
        guard !scrubber.isFast, let asset = photos?.asset(at: indexPath) else { return }
        cell.photo = asset
        statuses.show(on: cell)
        cell.hasSmallBadge = PhotoGridLayout.across(width: collectionView.bounds.width, idiom: traitCollection.userInterfaceIdiom) > 3
        if let thumbnail = thumbnailsBeforeReload[asset] { cell.thumbnail.image = thumbnail }
        cell.show { [images] show in
            let request = images.requestImage(for: asset, targetSize: currentThumbnailSize, contentMode: .aspectFill, options: nil) { image, _ in
                MainActor.assumeIsolated { show(image) }
            }
            return { images.cancelImageRequest(request) }
        }
    }

    override func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let isTop = kind == PhotoGridLayout.statusCardKind
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: isTop ? "top" : "header", for: indexPath)
        (view as? PhotoHeader)?.label.text = photos?.sections[indexPath.section].name
        (view as? UICollectionViewCell)?.contentConfiguration = top
        return view
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        images.startCachingImages(for: indexPaths.compactMap { photos?.asset(at: $0) }, targetSize: thumbnailSize, contentMode: .aspectFill, options: nil)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        images.stopCachingImages(for: indexPaths.compactMap { photos?.asset(at: $0) }, targetSize: thumbnailSize, contentMode: .aspectFill, options: nil)
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? PhotoCell else { return }
        statuses.show(on: cell)
        statuses.lookUpNewCells()
    }

    override func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard !scrubber.isFast else { return }
        self.collectionView(collectionView, cancelPrefetchingForItemsAt: [indexPath])
    }
}

extension UICollectionView {
    /// Reloads, and keeps the first photo on screen that's still there where it was. At the top, it stays at the top.
    func reloadData(after change: () -> Void, newIndexPath: (IndexPath) -> IndexPath?) {
        let isAtTop = contentOffset.y <= -adjustedContentInset.top
        let shown = isAtTop ? [] : indexPathsForVisibleItems.sorted().compactMap { layoutAttributesForItem(at: $0) }
        let offset = contentOffset.y
        change()
        reloadData()
        var kept: (indexPath: IndexPath, oldY: CGFloat)?
        for photo in shown where kept == nil {
            kept = newIndexPath(photo.indexPath).map { ($0, photo.frame.minY) }
        }
        // Showing the photo measures the headers above it, which were estimates, so it can take a second try.
        for _ in 0..<2 {
            layoutIfNeeded()
            let moved = kept.flatMap { photo in layoutAttributesForItem(at: photo.indexPath).map { $0.frame.minY - photo.oldY } } ?? 0
            let end = contentSize.height + adjustedContentInset.bottom - bounds.height
            contentOffset.y = max(min(offset + moved, end), -adjustedContentInset.top)
        }
    }
}
