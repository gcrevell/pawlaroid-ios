import Photos
import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct ScrubberScrollTests {
    private let photos = GridPhotos.made(2000)
    private let grid: Grid
    private var scroll: ScrubberScroll { ScrubberScroll(grid: grid.view, photos: photos) }

    init() { self.init(textSize: .large) }

    private init(textSize: UIContentSizeCategory) { grid = Grid(photos, textSize: textSize) }

    @Test("Each scroll offset gives a place that scrolls back to it", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func roundTrip(textSize: UIContentSizeCategory) {
        let test = Self(textSize: textSize)
        var last = 0.0
        for offset in stride(from: 100, to: test.scroll.bottom, by: 777) {
            test.grid.scroll(to: offset)
            let place = test.scroll.place
            #expect(place > last)
            #expect(abs(test.scroll.offset(at: place) - test.grid.view.contentOffset.y) < 1)
            last = place
        }
    }

    @Test("A photo's place scrolls it to right under its header", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge,
    ])
    func underHeader(textSize: UIContentSizeCategory) throws {
        let test = Self(textSize: textSize), grid = test.grid
        let photo = try #require(photos.indexPath(of: 600))
        for _ in 0..<2 { grid.scroll(to: test.scroll.offset(at: photos.timeline.place(of: 600))) }
        let header = try #require(grid.header(photo.section))
        #expect(abs(try #require(grid.place(of: photo)) - 100 - header.height) < 1)
    }

    @Test("The ends of the timeline are the ends of the grid")
    func ends() {
        for _ in 0..<2 { grid.scroll(to: scroll.offset(at: 1)) }
        #expect(grid.view.contentOffset.y == grid.view.contentSize.height + 60 - 874)
        #expect(abs(scroll.place - 1) < 0.0001)
        #expect(scroll.offset(at: 0) == -100)
    }

    @Test("The section at a place is the one whose header is pinned there, even in the gap after its last photo")
    func section() throws {
        for photo in [3, 130, 399, 400, 1000] {
            let place = photos.timeline.place(of: photo)
            for place in [place, place + 0.0001, (place + photos.timeline.place(of: photo + 1)) / 2] {
                for _ in 0..<2 { grid.scroll(to: scroll.offset(at: place)) }
                let pinned = try #require(photos.sections.indices.last { (grid.header($0)?.minY ?? .infinity) <= grid.view.contentOffset.y + 101 })
                #expect(scroll.section(at: place) == photos.sections[pinned])
            }
        }
    }

    @Test("Once the next header has pushed the pinned one half off, the place is in the next section")
    func sectionBetweenHeaders() {
        for section in photos.sections.dropFirst().prefix(5) {
            let place = photos.timeline.place(of: section.photos.lowerBound)
            #expect(scroll.section(at: place - 0.0000001) == section)
        }
    }

    @Test("A header is pinned once the first one reaches the top, and never with nothing to scroll", arguments: [0, 1, 9, 2000])
    func pinned(count: Int) {
        let photos = GridPhotos.made(count), grid = Grid(photos)
        let scroll = ScrubberScroll(grid: grid.view, photos: photos)
        #expect(!scroll.isHeaderPinned)
        grid.scroll(to: min(50, scroll.bottom))
        #expect(scroll.isHeaderPinned == (count == 2000))
    }
}

extension GridPhotos {
    /// Three photos a day, back from today, with a year missing after the first 400, and the last two undated.
    static func made(_ count: Int) -> GridPhotos {
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        return GridPhotos((0..<count).map { photo in
            let daysAgo = Double(photo / 3 + (photo < 400 ? 0 : 365))
            return LibraryPhoto(
                localId: "\(photo)", mediaType: .image, mediaSubtypes: [],
                takenAt: photo < count - 2 ? today - daysAgo * 86_400 - Double(photo % 3) * 60 : nil, modifiedAt: nil)
        }, assets: PHFetchResult(), after: nil, today: today)
    }
}

extension Grid {
    convenience init(_ photos: GridPhotos, textSize: UIContentSizeCategory = .large) {
        self.init(width: 402, height: 874, idiom: .phone, textSize: textSize, counts: photos.sections.map(\.photos.count))
        view.contentInset = UIEdgeInsets(top: 100, left: 0, bottom: 60, right: 0)
        scroll(to: -100)
    }
}
