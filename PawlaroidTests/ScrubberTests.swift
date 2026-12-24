import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct ScrubberTests {
    private final class FakeTouch: UITouch {
        var y: CGFloat = 0
        var time = 0.0

        override func location(in view: UIView?) -> CGPoint { CGPoint(x: 380, y: y) }
        override var timestamp: TimeInterval { time }
    }

    private final class TrackpadScroll: UIEvent {
        override var type: EventType { .scroll }
    }

    private let grid: Grid
    private let scrubber: Scrubber
    private let touch = FakeTouch()

    init() {
        let photos = GridPhotos.made(2000)
        grid = Grid(photos)
        scrubber = Scrubber(grid: grid.view) {}
        scrubber.photos = photos
    }

    private func hold(at offset: CGFloat) {
        grid.scroll(to: offset)
        scrubber.follow()
        touch.y = scrubber.center.y + 15
        _ = scrubber.beginTracking(touch, with: nil)
    }

    private func drag(by distance: CGFloat, seconds: Double = 1) {
        touch.y += distance
        touch.time += seconds
        _ = scrubber.continueTracking(touch, with: nil)
    }

    @Test("The handle shows once a header is pinned, and moves down as the grid scrolls")
    func follows() {
        scrubber.follow()
        #expect(scrubber.alpha == 0)
        grid.scroll(to: 50)
        scrubber.follow()
        #expect(scrubber.alpha == 1)
        let center = scrubber.center.y
        grid.scroll(to: 9000)
        scrubber.follow()
        #expect(scrubber.center.y > center)
    }

    @Test("Taking hold of the handle and letting go move neither the photos nor the handle")
    func holdStill() {
        hold(at: 9000)
        let center = scrubber.center
        drag(by: 0)
        scrubber.endTracking(touch, with: nil)
        #expect(grid.view.contentOffset.y == 9000)
        #expect(scrubber.center == center)
    }

    @Test("The handle stays under the finger to both ends, and where it is when it's let go", arguments: [-1.0, 1])
    func stayUnderFinger(direction: CGFloat) {
        hold(at: 20_000)
        for _ in 0..<20 {
            drag(by: direction * 7)
            #expect(abs(touch.y - 15 - scrubber.center.y) < 0.001)
        }
        let center = scrubber.center.y
        scrubber.endTracking(touch, with: nil)
        #expect(abs(scrubber.center.y - center) < 1)

        _ = scrubber.beginTracking(touch, with: nil)
        drag(by: direction * 2000)
        #expect(grid.view.contentOffset.y == (direction < 0 ? -100 : grid.view.contentSize.height + 60 - 874))
        drag(by: direction * -2000)
        #expect(abs(scrubber.center.y - center) < 1)
    }

    @Test("On iPad, the whole handle can be touched above the corner that resizes the window")
    func windowCorner() {
        grid.view.traitOverrides.userInterfaceIdiom = .pad
        grid.view.updateTraitsIfNeeded()
        hold(at: 9000)
        drag(by: 2000)
        #expect(scrubber.frame.maxY + 8 <= grid.view.bounds.height - 48)
    }

    @Test("Turning the device during a drag doesn't make the photos jump on the next move")
    func rotate() {
        hold(at: 9000)
        drag(by: 20)
        grid.view.frame.size = CGSize(width: 874, height: 402)
        grid.view.layoutIfNeeded()
        scrubber.follow()
        let offset = grid.view.contentOffset.y, center = scrubber.center.y
        drag(by: -300)
        #expect(grid.view.contentOffset.y == offset)
        drag(by: 5)
        #expect(abs(scrubber.center.y - center - 5) < 0.001)
    }

    @Test("A change to the library during a drag keeps the handle under the finger", arguments: [2600, 700, 0])
    func libraryChange(count: Int) {
        hold(at: 9000)
        drag(by: 20)
        let center = scrubber.center.y, photos = GridPhotos.made(count)
        grid.view.reloadData(after: {
            grid.counts = photos.sections.map(\.photos.count)
            scrubber.photos = photos
        }, newIndexPath: { _ in nil })
        scrubber.follow()
        #expect(scrubber.center.y == center)
        drag(by: 1)
        #expect(abs(scrubber.center.y - center - 1) < 0.001)
        #expect(grid.view.contentOffset.y >= -100)
    }

    @Test("The details show while the handle is held, and say the section at both ends")
    func details() {
        scrubber.follow()
        #expect(scrubber.details.alpha == 0)
        hold(at: 9000)
        #expect(scrubber.details.alpha == 1)
        drag(by: -2000)
        #expect(scrubber.details.name.text == "Today")
        #expect(scrubber.details.count.text == "3 photos")
        drag(by: 4000)
        #expect(scrubber.details.name.text == "No date")
        #expect(scrubber.details.count.text == "2 photos")
        scrubber.endTracking(touch, with: nil)
        #expect(scrubber.details.alpha == 0)
    }

    @Test("Bars that change during a drag leave the photos and the handle where they are")
    func barsChange() {
        hold(at: 9000)
        drag(by: 20)
        let offset = grid.view.contentOffset.y, center = scrubber.center.y
        scrubber.details.timeline = GridPhotos.made(500).timeline
        scrubber.details.layoutIfNeeded()
        drag(by: 0)
        #expect(grid.view.contentOffset.y == offset && scrubber.center.y == center)
        drag(by: 1)
        #expect(abs(scrubber.center.y - center - 1) < 0.001)
    }

    @Test("Losing the touch lets go, and the grid scrolls again")
    func cancel() {
        hold(at: 9000)
        #expect(!grid.view.isScrollEnabled)
        scrubber.cancelTracking(with: nil)
        #expect(grid.view.isScrollEnabled)
        grid.scroll(to: 20_000)
        let center = scrubber.center.y
        scrubber.follow()
        #expect(scrubber.center.y > center)
    }

    @Test("A drag is fast until the finger slows down or stops")
    func fast() async throws {
        hold(at: 9000)
        drag(by: 1)
        #expect(!scrubber.isFast)
        drag(by: 100, seconds: 0.01)
        #expect(scrubber.isFast)
        let start = ContinuousClock.now
        while scrubber.isFast, start.duration(to: .now) < .seconds(10) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!scrubber.isFast)
    }

    @Test("Letting go right after a fast move ends it", arguments: [true, false])
    func fastUntilLetGo(isCanceled: Bool) {
        hold(at: 9000)
        drag(by: 100, seconds: 0.01)
        if isCanceled { scrubber.cancelTracking(with: nil) } else { scrubber.endTracking(touch, with: nil) }
        #expect(!scrubber.isFast)
    }

    @Test("The handle takes touches 44 points wide, and leaves trackpad scrolls to the photos")
    func touchArea() {
        #expect(scrubber.point(inside: CGPoint(x: -5, y: -7), with: nil))
        #expect(scrubber.point(inside: CGPoint(x: 37, y: 59), with: nil))
        #expect(!scrubber.point(inside: CGPoint(x: -7, y: 20), with: nil))
        #expect(!scrubber.point(inside: CGPoint(x: 16, y: 26), with: TrackpadScroll()))
    }
}
