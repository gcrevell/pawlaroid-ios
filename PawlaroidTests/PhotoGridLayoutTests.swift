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
}

@MainActor
private final class Grid: NSObject, UICollectionViewDataSource {
    let view: UICollectionView

    init(width: CGFloat, height: CGFloat, idiom: UIUserInterfaceIdiom) {
        view = UICollectionView(frame: CGRect(x: 0, y: 0, width: width, height: height), collectionViewLayout: PhotoGridLayout.make())
        super.init()
        view.traitOverrides.userInterfaceIdiom = idiom
        view.contentInsetAdjustmentBehavior = .never
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "photo")
        for kind in [PhotoGridLayout.statusCardKind, UICollectionView.elementKindSectionHeader] {
            view.register(UICollectionReusableView.self, forSupplementaryViewOfKind: kind, withReuseIdentifier: kind)
        }
        view.dataSource = self
        view.updateTraitsIfNeeded()
        view.layoutIfNeeded()
    }

    var photo: CGRect {
        view.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame ?? .zero
    }

    var across: Int {
        (0..<numberOfItems).count { view.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame.minY == photo.minY }
    }

    func header(_ section: Int) -> CGRect? {
        frame(of: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))
    }

    func frame(of kind: String, at indexPath: IndexPath) -> CGRect? {
        view.collectionViewLayout.layoutAttributesForSupplementaryView(ofKind: kind, at: indexPath)?.frame
    }

    func scroll(to y: CGFloat) {
        view.contentOffset.y = y
        view.layoutIfNeeded()
    }

    private let numberOfItems = 40

    func numberOfSections(in collectionView: UICollectionView) -> Int { 3 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { numberOfItems }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: indexPath)
    }
}
