import Photos
import SatelliteNebula
import SwiftUI

struct PhotoGrid<Top: View>: UIViewControllerRepresentable {
    let photos: GridPhotos
    @ViewBuilder let top: Top

    func makeUIViewController(context: Context) -> PhotoGridController { PhotoGridController() }

    func updateUIViewController(_ controller: PhotoGridController, context: Context) {
        controller.show(photos, top: UIHostingConfiguration { top }.margins(.all, 0).minSize(width: 0, height: 0))
    }
}

final class PhotoGridController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    private var photos: GridPhotos?
    private var top: (any UIContentConfiguration)?
    private let images = PHCachingImageManager()
    private var thumbnailSize = CGSize.zero

    init() { super.init(collectionViewLayout: PhotoGridLayout.make()) }

    required init?(coder: NSCoder) { fatalError("PhotoGridController is only made in code. Call init().") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = UIColor(.surfacePage)
        collectionView.allowsSelection = false
        collectionView.contentInset.bottom = 26
        collectionView.topEdgeEffect.isHidden = true
        collectionView.prefetchDataSource = self
        collectionView.register(PhotoCell.self, forCellWithReuseIdentifier: "photo")
        collectionView.register(PhotoHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        collectionView.register(UICollectionViewCell.self, forSupplementaryViewOfKind: PhotoGridLayout.statusCardKind, withReuseIdentifier: "top")
    }

    func show(_ photos: GridPhotos, top: some UIContentConfiguration) {
        self.top = top
        if photos.id != self.photos?.id {
            self.photos = photos
            images.stopCachingImagesForAllAssets()
            collectionView.reloadData()
        } else if let view = collectionView.supplementaryView(forElementKind: PhotoGridLayout.statusCardKind, at: IndexPath(index: 0)) as? UICollectionViewCell {
            view.contentConfiguration = top
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        navigationController?.topViewController?.setContentScrollView(collectionView)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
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
        if let cell = cell as? PhotoCell, let asset = photos?.asset(at: indexPath) {
            cell.show { [images] show in
                let request = images.requestImage(for: asset, targetSize: currentThumbnailSize, contentMode: .aspectFill, options: nil) { image, _ in
                    MainActor.assumeIsolated { show(image) }
                }
                return { images.cancelImageRequest(request) }
            }
        }
        return cell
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

    override func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        self.collectionView(collectionView, cancelPrefetchingForItemsAt: [indexPath])
    }
}
