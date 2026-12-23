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
