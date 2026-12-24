import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct PhotoGridLayoutTests {
    @Test("A phone fits as many photos across as stay 90 points wide", arguments: [
        (375.0, 3, 110), (390, 3, 115), (402, 3, 119), (414, 4, 91), (440, 4, 98), (466, 4, 104), (669, 6, 101),
    ])
    func phone(width: Double, across: Int, side: Int) {
        let grid = Grid(width: width, height: 900, idiom: .phone)
        #expect(grid.across == across)
        #expect(Int(grid.photo.width.rounded()) == side)
        #expect(abs(grid.photo.width - grid.photo.height) < 0.5)
    }

    @Test("An iPad fits as many photos across as stay 150 points wide", arguments: [
        (744.0, 1133.0, 4), (1133, 744, 7), (320, 1133, 1),
    ])
    func pad(width: Double, height: Double, across: Int) {
        let grid = Grid(width: width, height: height, idiom: .pad)
        #expect(grid.across == across)
        #expect(grid.photo.width >= 150)
    }

    @Test("Side safe areas leave less width for photos")
    func sideSafeAreas() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        let controller = UIViewController()
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let grid = Grid(width: 874, height: 402, idiom: .phone)
        controller.view.addSubview(grid.view)
        window.layoutIfNeeded()
        #expect(grid.view.safeAreaInsets.left == 62)
        #expect(grid.view.safeAreaInsets.right == 62)
        #expect(grid.across == 7)
    }

    @Test("Changing the width works out the number across again")
    func resize() {
        let grid = Grid(width: 744, height: 1133, idiom: .pad)
        grid.view.frame.size = CGSize(width: 1133, height: 744)
        grid.view.layoutIfNeeded()
        #expect(grid.across == 7)
        #expect(abs(grid.photo.width - grid.photo.height) < 0.5)
    }

    @Test("The status card is above the first header, and a header stays at the top until the next one arrives")
    func headers() throws {
        let grid = Grid(width: 402, height: 874, idiom: .phone)
        let card = try #require(grid.frame(of: PhotoGridLayout.statusCardKind, at: IndexPath(index: 0)))
        let first = try #require(grid.header(0))
        #expect(card.minY == 0)
        #expect(first.minY == card.maxY)
        #expect(first.width == 402)

        grid.view.contentInset.top = 100
        grid.scroll(to: first.minY + 200)
        #expect(grid.header(0)?.minY == first.minY + 300)

        let next = try #require(grid.header(1))
        grid.scroll(to: next.minY - 110)
        #expect(grid.header(0)?.maxY == grid.header(1)?.minY)
    }

    @Test("Photos added above and removed on screen don't move the ones that stay", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func keepsPlace(textSize: UIContentSizeCategory) throws {
        let grid = Grid(width: 402, height: 874, idiom: .phone, textSize: textSize)
        grid.scroll(to: try #require(grid.header(2)).minY - 300)
        let first = try #require(grid.view.indexPathsForVisibleItems.min())
        let kept = IndexPath(item: first.item + 1, section: first.section)
        let before = try #require(grid.place(of: kept))

        grid.view.reloadData(after: { grid.counts = [100, 7, 39, 40] }) { old in
            old == first ? nil : IndexPath(item: old.item - (old.section == first.section ? 1 : 0), section: old.section + 1)
        }
        grid.view.layoutIfNeeded()
        let after = try #require(grid.place(of: IndexPath(item: kept.item - 1, section: kept.section + 1)))
        #expect(abs(after - before) < 1)
    }

    @Test("A grid at the top stays there when photos are added")
    func staysAtTop() {
        let grid = Grid(width: 402, height: 874, idiom: .phone)
        grid.view.reloadData(after: { grid.counts = [100, 40, 40, 40] }) { IndexPath(item: $0.item, section: $0.section + 1) }
        #expect(grid.view.contentOffset.y == 0)
    }

    @Test("Removing most photos doesn't leave the grid scrolled past the end")
    func shrinks() {
        let grid = Grid(width: 402, height: 874, idiom: .phone)
        grid.scroll(to: grid.view.contentSize.height - 874)
        grid.view.reloadData(after: { grid.counts = [2] }) { _ in nil }
        #expect(grid.view.contentOffset.y == 0)
    }
}

@MainActor
final class Grid: NSObject, UICollectionViewDataSource {
    let view: UICollectionView

    init(width: CGFloat, height: CGFloat, idiom: UIUserInterfaceIdiom, textSize: UIContentSizeCategory = .large, counts: [Int] = [40, 40, 40]) {
        self.counts = counts
        view = UICollectionView(frame: CGRect(x: 0, y: 0, width: width, height: height), collectionViewLayout: PhotoGridLayout.make())
        super.init()
        view.traitOverrides.userInterfaceIdiom = idiom
        view.traitOverrides.preferredContentSizeCategory = textSize
        view.contentInsetAdjustmentBehavior = .never
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "photo")
        view.register(UICollectionReusableView.self, forSupplementaryViewOfKind: PhotoGridLayout.statusCardKind, withReuseIdentifier: PhotoGridLayout.statusCardKind)
        let header = UICollectionView.elementKindSectionHeader
        view.register(PhotoHeader.self, forSupplementaryViewOfKind: header, withReuseIdentifier: header)
        view.dataSource = self
        view.updateTraitsIfNeeded()
        view.layoutIfNeeded()
    }

    var photo: CGRect {
        view.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame ?? .zero
    }

    var across: Int {
        (0..<counts[0]).count { view.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame.minY == photo.minY }
    }

    func header(_ section: Int) -> CGRect? {
        frame(of: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))
    }

    func frame(of kind: String, at indexPath: IndexPath) -> CGRect? {
        view.collectionViewLayout.layoutAttributesForSupplementaryView(ofKind: kind, at: indexPath)?.frame
    }

    func place(of photo: IndexPath) -> CGFloat? {
        view.layoutAttributesForItem(at: photo).map { $0.frame.minY - view.contentOffset.y }
    }

    func scroll(to y: CGFloat) {
        view.contentOffset.y = y
        view.layoutIfNeeded()
    }

    var counts: [Int]

    func numberOfSections(in collectionView: UICollectionView) -> Int { counts.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { counts[section] }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: indexPath)
        (view as? PhotoHeader)?.label.text = "December 22"
        return view
    }
}
