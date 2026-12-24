import UIKit

/// Stands in for the handle with VoiceOver, going from section to section. It stays in the grid's side margin, so it covers no photos.
final class TimelineControl: UIView {
    var photos: GridPhotos? {
        didSet { if photos?.id != oldValue?.id { lastStep = nil } }
    }

    private let grid: UICollectionView
    /// The oldest sections can't scroll up to the top, so the grid's position alone can't tell which one a step went to.
    private var lastStep: Int?

    init(grid: UICollectionView) {
        self.grid = grid
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityRespondsToUserInteraction = true
        accessibilityLabel = "Library timeline"
        accessibilityHint = "Double-tap to go to its photos."
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("TimelineControl is only made in code. Call init(grid:).") }

    /// Fits the control to the grid, and forgets the last step once the grid is somewhere else.
    func follow() {
        let left = grid.bounds.width - grid.safeAreaInsets.right - PhotoGridLayout.margin, top = grid.adjustedContentInset.top
        frame = CGRect(x: left, y: top, width: grid.bounds.width - left, height: grid.bounds.height - grid.safeAreaInsets.bottom - top)
        guard let photos, let lastStep else { return }
        if abs(ScrubberScroll(grid: grid, photos: photos).offset(ofSection: lastStep) - grid.contentOffset.y) >= 1 { self.lastStep = nil }
    }

    override var isAccessibilityElement: Bool {
        get { photos?.sections.isEmpty == false }
        set {}
    }

    override var accessibilityValue: String? {
        get {
            guard let photos, let section else { return nil }
            let count = photos.sections[section].photos.count
            return "\(photos.sections[section].name), \(count == 1 ? "1 photo" : "\(count.formatted()) photos")"
        }
        set {}
    }

    override func accessibilityIncrement() { step(by: -1) }

    override func accessibilityDecrement() { step(by: 1) }

    /// VoiceOver goes to the grid's first photo on a swipe out of the control, wherever the grid is, so this moves it to the section instead.
    override func accessibilityActivate() -> Bool {
        guard let section else { return false }
        if header(of: section) == nil { go(to: section) }
        guard let header = header(of: section) else { return false }
        UIAccessibility.post(notification: .layoutChanged, argument: header.label)
        return true
    }

    func header(of section: Int) -> PhotoHeader? {
        grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)) as? PhotoHeader
    }

    private var section: Int? { lastStep ?? photos.flatMap { ScrubberScroll(grid: grid, photos: $0).section } }

    private func step(by sections: Int) {
        guard let photos, let section = section.map({ $0 + sections }), photos.sections.indices.contains(section) else { return }
        go(to: section)
    }

    private func go(to section: Int) {
        guard let photos else { return }
        grid.stopScrollingAndZooming()
        // The first layout measures the headers that come on screen.
        for _ in 0..<2 {
            grid.contentOffset.y = ScrubberScroll(grid: grid, photos: photos).offset(ofSection: section)
            grid.layoutIfNeeded()
        }
        lastStep = section
    }
}
