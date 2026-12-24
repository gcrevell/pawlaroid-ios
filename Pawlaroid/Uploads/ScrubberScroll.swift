import UIKit

/// Turns places in the timeline into scroll offsets of the photo grid and back.
/// Headers have estimated heights until they show, so an offset is only right until the next scroll.
@MainActor
struct ScrubberScroll {
    let grid: UICollectionView
    let photos: GridPhotos

    private var top: CGFloat { -grid.adjustedContentInset.top }
    var bottom: CGFloat { max(grid.contentSize.height + grid.adjustedContentInset.bottom - grid.bounds.height, top) }

    var isHeaderPinned: Bool {
        let first = offset(of: 0)
        return photos.count > 0 && bottom > first && grid.contentOffset.y > first + 0.5
    }

    /// The section whose header is at the top.
    var section: Int? {
        let atTop = photos.sections.lastIndex { offset(of: $0.photos.lowerBound) < grid.contentOffset.y + 0.5 }
        return atTop ?? photos.sections.indices.first
    }

    func offset(ofSection section: Int) -> CGFloat { min(offset(of: photos.sections[section].photos.lowerBound), bottom) }

    func offset(at place: Double) -> CGFloat {
        guard place > 0, let offset = topRow(at: place)?.offset else { return top }
        guard place < 1 else { return bottom }
        let (start, speed) = lastStretch
        return min(max(offset > start ? start + (offset - start) * speed : offset, top), bottom)
    }

    /// The one whose header is pinned, or has pushed the last one half off. Near the end, where the oldest photos can't
    /// scroll up that far, it's the one the place is in.
    func section(at place: Double) -> PhotoSection? {
        guard let (row, offset) = topRow(at: place) else { return nil }
        let photo = self.offset(of: row.upperBound) - offset < 22 ? row.upperBound : row.lowerBound
        return photos.indexPath(of: min(photo, photos.count - 1)).map { photos.sections[$0.section] }
    }

    private func topRow(at place: Double) -> (photos: Range<Int>, offset: CGFloat)? {
        guard let photo = photos.timeline.photo(at: place) else { return nil }
        var row = row(of: photo)
        if self.place(of: row.lowerBound) > place { row = self.row(of: row.lowerBound - 1) }
        let first = self.place(of: row.lowerBound), next = self.place(of: row.upperBound)
        let part = next > first ? (place - first) / (next - first) : 0
        return (row, offset(of: row.lowerBound) + part * (offset(of: row.upperBound) - offset(of: row.lowerBound)))
    }

    var place: Double {
        guard isHeaderPinned else { return 0 }
        let (start, speed) = lastStretch
        var offset = grid.contentOffset.y
        if offset > start { offset = start + (offset - start) / speed }
        var low = 0, high = photos.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if self.offset(of: middle) <= offset { low = middle } else { high = middle }
        }
        let row = row(of: low)
        let first = self.offset(of: row.lowerBound), next = self.offset(of: row.upperBound)
        let part = next > first ? min((offset - first) / (next - first), 1) : 0
        return place(of: row.lowerBound) + part * (place(of: row.upperBound) - place(of: row.lowerBound))
    }

    /// The oldest photos can't scroll up to the header, so near the end the grid moves slower than the places, and both get there together.
    private var lastStretch: (start: CGFloat, speed: CGFloat) {
        let start = max(offset(of: 0), bottom - 4000)
        return (start, max(bottom - start, 1) / max(offset(of: photos.count) - start, 1))
    }

    private func place(of photo: Int) -> Double { photo < photos.count ? photos.timeline.place(of: photo) : 1 }

    /// Puts the photo right under its pinned header. After the last photo comes the end of its row.
    private func offset(of photo: Int) -> CGFloat {
        let header = UICollectionView.elementKindSectionHeader
        guard let indexPath = photos.indexPath(of: min(photo, photos.count - 1)),
              let frame = grid.layoutAttributesForItem(at: indexPath)?.frame,
              let headerFrame = grid.layoutAttributesForSupplementaryElement(ofKind: header, at: IndexPath(item: 0, section: indexPath.section))?.frame
        else { return top }
        return (photo < photos.count ? frame.minY : frame.maxY) - headerFrame.height + top
    }

    private func row(of photo: Int) -> Range<Int> {
        guard let indexPath = photos.indexPath(of: photo) else { return photo..<photo }
        let width = grid.bounds.width - grid.safeAreaInsets.left - grid.safeAreaInsets.right
        let across = PhotoGridLayout.across(width: width, idiom: grid.traitCollection.userInterfaceIdiom)
        let first = photo - indexPath.item % across
        return first..<min(first + across, photos.sections[indexPath.section].photos.upperBound)
    }
}
