import SatelliteNebula
import SwiftUI

/// The handle on the right edge, which scrolls the whole library in one drag.
final class Scrubber: UIControl {
    var photos: GridPhotos?

    private let grid: UICollectionView
    private var place = 0.0
    private var held: (fingerToCenter: CGFloat, track: ClosedRange<CGFloat>)?

    init(grid: UICollectionView) {
        self.grid = grid
        super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 52))
        alpha = 0
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.cornerConfiguration = .capsule()
        glass.isUserInteractionEnabled = false
        glass.frame = bounds
        addSubview(glass)
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let chevrons = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down", withConfiguration: symbol))
        chevrons.tintColor = UIColor(.textPrimary)
        chevrons.contentMode = .center
        chevrons.isAccessibilityElement = false
        chevrons.frame = bounds
        glass.contentView.addSubview(chevrons)
    }

    required init?(coder: NSCoder) { fatalError("Scrubber is only made in code. Call init(grid:).") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        event?.type != .scroll && bounds.insetBy(dx: -6, dy: -8).contains(point)
    }

    /// Moves the handle to where the grid is. While it's held, it stays under the finger instead.
    func follow() {
        guard let photos else { return }
        let scroll = ScrubberScroll(grid: grid, photos: photos), track = track
        if held?.track != track { place = scroll.place }
        center = CGPoint(x: grid.bounds.width - grid.safeAreaInsets.right - 22, y: track.lowerBound + place * (track.upperBound - track.lowerBound))
        let shown: CGFloat = held != nil || scroll.isHeaderPinned ? 1 : 0
        if alpha != shown { UIView.animate(withDuration: 0.2, delay: 0, options: .allowUserInteraction) { self.alpha = shown } }
    }

    private var track: ClosedRange<CGFloat> {
        let header = 27 + UIFontMetrics(forTextStyle: .title3).scaledValue(for: 24, compatibleWith: traitCollection)
        let top = grid.adjustedContentInset.top + header + 27
        // A touch in the bottom corner of an iPad window resizes it, so the handle stops above that.
        let bottom = grid.traitCollection.userInterfaceIdiom == .pad ? 82 : grid.safeAreaInsets.bottom + 22
        return top...max(grid.bounds.height - bottom, top + 1)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard let photos else { return false }
        grid.stopScrollingAndZooming()
        grid.isScrollEnabled = false
        grid.contentOffset.y = min(grid.contentOffset.y, ScrubberScroll(grid: grid, photos: photos).bottom)
        hold(touch)
        return true
    }

    private func hold(_ touch: UITouch) { held = (center.y - touch.location(in: superview).y, track) }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard let photos, let held else { return false }
        let track = held.track
        guard track == self.track else {
            hold(touch)
            return true
        }
        let center = min(max(touch.location(in: superview).y + held.fingerToCenter, track.lowerBound), track.upperBound)
        guard center != self.center.y else { return true }
        place = (center - track.lowerBound) / (track.upperBound - track.lowerBound)
        // The first layout measures the headers that come on screen.
        for _ in 0..<2 {
            grid.contentOffset.y = ScrubberScroll(grid: grid, photos: photos).offset(at: place)
            grid.layoutIfNeeded()
        }
        follow()
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { letGo() }

    override func cancelTracking(with event: UIEvent?) { letGo() }

    private func letGo() {
        held = nil
        grid.isScrollEnabled = true
        follow()
    }
}
