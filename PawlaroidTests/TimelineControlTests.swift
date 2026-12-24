import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct TimelineControlTests {
    private let photos: GridPhotos
    private let grid: Grid
    private let control: TimelineControl

    init() { self.init(count: 2000) }

    private init(count: Int, textSize: UIContentSizeCategory = .large) {
        photos = GridPhotos.made(count)
        grid = Grid(photos, textSize: textSize)
        control = TimelineControl(grid: grid.view)
        control.photos = photos
    }

    private func value(_ section: Int) -> String {
        let count = photos.sections[section].photos.count
        return "\(photos.sections[section].name), \(count) photo\(count == 1 ? "" : "s")"
    }

    /// The header's distance from the top of the grid, which is under the navigation bar.
    private func top(ofHeader section: Int) throws -> CGFloat {
        try #require(grid.header(section)).minY - grid.view.contentOffset.y - 100
    }

    @Test("Swiping down goes to each older section's header and stops at the last, and swiping up comes back", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func steps(textSize: UIContentSizeCategory) throws {
        let test = Self(count: 2000, textSize: textSize), view = test.grid.view, last = photos.sections.count - 1
        var end: CGFloat { view.contentSize.height + 60 - 874 }
        func expect(_ section: Int) throws {
            #expect(test.control.accessibilityValue == value(section))
            let top = try test.top(ofHeader: section)
            #expect(abs(top) < 1 || top > 0 && abs(view.contentOffset.y - end) < 1)
        }
        #expect(test.control.accessibilityValue == value(0))
        for section in 1...last {
            test.control.accessibilityDecrement()
            test.control.follow()
            try expect(section)
        }
        #expect(photos.sections[last].name == "No date")
        test.control.accessibilityDecrement()
        try expect(last)
        for section in (0..<last).reversed() {
            test.control.accessibilityIncrement()
            try expect(section)
        }
        let offset = view.contentOffset.y
        test.control.accessibilityIncrement()
        try expect(0)
        #expect(view.contentOffset.y == offset)
    }

    @Test("Stepping starts from the section scrolled to, not the last one stepped to")
    func scrolled() throws {
        control.accessibilityDecrement()
        let photo = try #require(photos.indexPath(of: 1000))
        for _ in 0..<2 { grid.scroll(to: grid.view.contentOffset.y + (try #require(grid.place(of: photo))) - 300) }
        control.follow()
        let shown = try #require(photos.sections.indices.last { grid.header($0)!.minY <= grid.view.contentOffset.y + 100 })
        #expect(shown > 5)
        #expect(control.accessibilityValue == value(shown))
        control.accessibilityIncrement()
        #expect(control.accessibilityValue == value(shown - 1))
    }

    @Test("Sections that all fit on screen can be stepped through too")
    func nothingToScroll() {
        let test = Self(count: 5), sections = test.photos.sections
        #expect(sections.map(\.name) == ["Today", "No date"])
        #expect(test.control.accessibilityValue == "Today, 3 photos")
        test.control.accessibilityDecrement()
        #expect(test.control.accessibilityValue == "No date, 2 photos")
        test.control.accessibilityIncrement()
        #expect(test.control.accessibilityValue == "Today, 3 photos")
    }

    private func stepToEnd() {
        for _ in photos.sections { control.accessibilityDecrement() }
        #expect(control.accessibilityValue == "No date, 2 photos")
    }

    @Test("After stepping to the end, scrolling away and back gives the section at the top")
    func scrollAwayAndBack() {
        stepToEnd()
        let end = grid.view.contentOffset.y
        for offset in [-100, end] {
            grid.scroll(to: offset)
            control.follow()
        }
        #expect(control.accessibilityValue == "Mar 2024, 33 photos")
    }

    @Test("A change to the library forgets the last step and counts the photos again")
    func libraryChange() {
        stepToEnd()
        control.photos = photos
        #expect(control.accessibilityValue == "No date, 2 photos")
        let fewer = GridPhotos.made(1500)
        grid.view.reloadData(after: {
            grid.counts = fewer.sections.map(\.photos.count)
            control.photos = fewer
        }, newIndexPath: { _ in nil })
        #expect(control.accessibilityValue != "No date, 2 photos")
        grid.scroll(to: -100)
        #expect(control.accessibilityValue == "Today, 3 photos")
    }

    @Test("A double-tap finds the header of the section, at the start, in the middle and at the end")
    func activate() throws {
        #expect(control.accessibilityActivate())
        for section in 1..<photos.sections.count {
            control.accessibilityDecrement()
            #expect(control.header(of: section) != nil)
            #expect(control.accessibilityActivate())
            #expect(control.accessibilityValue == value(section))
        }
    }

    @Test("The control comes before the photos, takes no touches, and covers none of them")
    func element() throws {
        #expect(control.isAccessibilityElement)
        #expect(control.accessibilityLabel == "Library timeline")
        #expect(control.accessibilityTraits == .adjustable)
        control.follow()
        #expect(control.frame.maxX == 402)
        #expect(control.hitTest(CGPoint(x: 8, y: 200), with: nil) == nil)
        for photo in 0..<grid.across {
            let frame = try #require(grid.view.layoutAttributesForItem(at: IndexPath(item: photo, section: 3))).frame
            #expect(frame.maxX <= control.frame.minX)
        }

        let controller = PhotoGridController(statuses: PhotoStatuses())
        let elements = try #require(controller.view.accessibilityElements)
        #expect(elements.count == 2)
        #expect(elements.first is TimelineControl)
        #expect(elements.last as? UIView == controller.collectionView)
    }

    @Test("An empty library has no control")
    func empty() {
        let control = Self(count: 0).control
        #expect(!control.isAccessibilityElement)
        #expect(control.accessibilityValue == nil)
        control.accessibilityDecrement()
        #expect(!control.accessibilityActivate())
    }
}
