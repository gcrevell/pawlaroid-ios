import UIKit

/// Stands in for the handle with VoiceOver, going from section to section. It stays in the grid's side margin, so it covers no photos.
final class TimelineControl: UIView {
    var photos: GridPhotos?

    private let grid: UICollectionView
    /// The oldest sections can't scroll up to the top, so the grid's position alone can't tell which one a step went to.
    private var lastStep: String?

    init(grid: UICollectionView) {
        self.grid = grid
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityRespondsToUserInteraction = true
        accessibilityLabel = "Library timeline"
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("TimelineControl is only made in code. Call init(grid:).") }

    func fitGrid() {
        let left = grid.bounds.width - grid.safeAreaInsets.right - PhotoGridLayout.margin, top = grid.adjustedContentInset.top
        frame = CGRect(x: left, y: top, width: grid.bounds.width - left, height: grid.bounds.height - grid.safeAreaInsets.bottom - top)
    }

    override var isAccessibilityElement: Bool {
        get { photos?.sections.isEmpty == false }
        set {}
    }

    override var accessibilityValue: String? {
        get {
            guard let photos, let section = section(in: photos) else { return nil }
            let count = photos.sections[section].photos.count
            return "\(photos.sections[section].name), \(count == 1 ? "1 photo" : "\(count.formatted()) photos")"
        }
        set {}
    }

    override func accessibilityIncrement() { step(by: -1) }

    override func accessibilityDecrement() { step(by: 1) }

    private func step(by sections: Int) {
        guard let photos, let section = section(in: photos).map({ $0 + sections }), photos.sections.indices.contains(section) else { return }
        lastStep = photos.sections[section].name
        grid.stopScrollingAndZooming()
        // The first layout measures the headers that come on screen.
        for _ in 0..<2 {
            grid.contentOffset.y = ScrubberScroll(grid: grid, photos: photos).offset(ofSection: section)
            grid.layoutIfNeeded()
        }
    }

    private func section(in photos: GridPhotos) -> Int? {
        let scroll = ScrubberScroll(grid: grid, photos: photos)
        if let section = photos.sections.firstIndex(where: { $0.name == lastStep }), abs(scroll.offset(ofSection: section) - grid.contentOffset.y) < 1 {
            return section
        }
        return scroll.section
    }
}
