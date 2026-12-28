import Photos
import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct PhotoCellTests {
    private final class Loads {
        var show: [@MainActor (UIImage?) -> Void] = []
        var canceled: [Int] = []

        func start(_ show: @escaping @MainActor (UIImage?) -> Void) -> () -> Void {
            self.show.append(show)
            let load = self.show.count - 1
            return { self.canceled.append(load) }
        }
    }

    private let cell = PhotoCell()
    private let loads = Loads()
    private let beach = UIImage(systemName: "beach.umbrella"), dog = UIImage(systemName: "dog")

    @Test("A thumbnail that arrives after its cell moved to another photo doesn't show")
    func lateThumbnail() {
        cell.show(loads.start)
        cell.prepareForReuse()
        cell.show(loads.start)
        loads.show[1](dog)
        loads.show[0](beach)
        #expect(cell.thumbnail.image === dog)
        #expect(loads.canceled == [0])
    }

    @Test("A reused cell shows nothing until its own thumbnail arrives")
    func reuse() {
        cell.show(loads.start)
        loads.show[0](beach)
        cell.prepareForReuse()
        #expect(cell.thumbnail.image == nil)
        loads.show[0](beach)
        #expect(cell.thumbnail.image == nil)
    }

    @Test("A sharper thumbnail replaces the first one, and a failed load keeps it")
    func sharperThumbnail() {
        cell.show(loads.start)
        loads.show[0](beach)
        loads.show[0](nil)
        #expect(cell.thumbnail.image === beach)
        loads.show[0](dog)
        #expect(cell.thumbnail.image === dog)
    }

    @Test("VoiceOver reads a photo's kind and date", arguments: [
        (.image, [], "Photo"), (.image, .photoLive, "Live Photo"), (.image, .photoScreenshot, "Screenshot"),
        (.video, [], "Video"), (.video, .videoScreenRecording, "Screen recording"),
    ] as [(PHAssetMediaType, PHAssetMediaSubtype, String)])
    func spokenName(type: PHAssetMediaType, subtypes: PHAssetMediaSubtype, kind: String) {
        func name(_ date: Date?) -> String {
            LibraryPhoto(localId: "", mediaType: type, mediaSubtypes: subtypes, takenAt: date, modifiedAt: nil).spokenName
        }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(name(date) == "\(kind), \(date.formatted(date: .long, time: .shortened))")
        #expect(name(nil) == "\(kind), no date")
    }

    @Test("A badge keeps its thumbnail, is read with the photo, and goes when the cell is reused")
    func badge() {
        cell.show(loads.start)
        loads.show[0](beach)
        cell.photo = FakePhoto("beach")
        #expect(cell.badge.isHidden)
        for (status, spoken) in [
            (.queued, "queued"), (.uploading, "uploading"), (.uploaded, "uploaded"), (.failed, "couldn't upload"), (.skipped, "skipped"),
        ] as [(PhotoStatus, String)] {
            cell.status = status
            #expect(!cell.badge.isHidden)
            #expect(cell.accessibilityLabel == "Photo, no date")
            #expect(cell.accessibilityValue == spoken)
        }
        #expect(cell.thumbnail.image === beach)
        #expect(loads.show.count == 1)

        cell.prepareForReuse()
        #expect(cell.badge.isHidden)
        #expect(cell.accessibilityValue == nil)
    }

    @Test("A badge is 26 points, or 22 when small", arguments: [(false, 26, 7), (true, 22, 5)] as [(Bool, CGFloat, CGFloat)])
    func badgeSize(isSmall: Bool, side: CGFloat, margin: CGFloat) {
        cell.frame = CGRect(x: 0, y: 0, width: 116, height: 116)
        cell.hasSmallBadge = isSmall
        cell.layoutIfNeeded()
        #expect(cell.badge.frame == CGRect(x: 116 - margin - side, y: 116 - margin - side, width: side, height: side))
    }

    @Test("An uploading badge widens to fit its number, stays in its corner, and narrows again", arguments: [false, true])
    func percent(isSmall: Bool) {
        cell.frame = CGRect(x: 0, y: 0, width: 116, height: 116)
        cell.hasSmallBadge = isSmall
        cell.status = .uploading
        cell.layoutIfNeeded()
        let round = cell.badge.frame
        var widths = [round.width]
        for percent in [7, 42, 100] {
            cell.percent = percent
            cell.layoutIfNeeded()
            widths.append(cell.badge.frame.width)
            #expect(cell.badge.frame.maxX == round.maxX && cell.badge.frame.height == round.height)
            #expect(cell.accessibilityValue == "uploading, \(percent)%")
        }
        #expect(widths == widths.sorted() && Set(widths).count == 4)

        cell.status = .uploaded
        cell.layoutIfNeeded()
        #expect(cell.badge.frame == round)
        #expect(cell.accessibilityValue == "uploaded")
    }

    @Test("A video's length hides when the badge leaves too little room, and comes back with the check", arguments: [("0:34", false), ("1:02:05", true)])
    func lengthBesideBadge(text: String, hides: Bool) {
        cell.frame = CGRect(x: 0, y: 0, width: 97, height: 97)
        cell.hasSmallBadge = true
        cell.length.text = text
        cell.status = .uploading
        cell.percent = 100
        cell.layoutIfNeeded()
        #expect(cell.length.isHidden == hides)

        cell.status = .uploaded
        cell.layoutIfNeeded()
        #expect(!cell.length.isHidden)
    }

    @Test("A video's length is in minutes and seconds, with hours when it has them", arguments: [
        (0.4, "0:00"), (34.4, "0:34"), (75, "1:15"), (3599.4, "59:59"), (3599.6, "1:00:00"), (3725, "1:02:05"), (.nan, nil),
    ] as [(TimeInterval, String?)])
    func length(seconds: TimeInterval, expected: String?) { #expect(PhotoCell.length(seconds) == expected) }

    @Test("VoiceOver can move from header to header")
    func headerTrait() { #expect(PhotoHeader().label.accessibilityTraits.contains(.header)) }

    @Test("A header stays solid while the next one pushes it")
    func solidHeader() {
        let header = PhotoHeader()
        header.alpha = 0.3
        header.apply(UICollectionViewLayoutAttributes())
        #expect(header.alpha == 1)
    }
}
