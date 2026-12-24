import Foundation
import Photos
import Testing
@testable import Pawlaroid

struct GridPhotosTests {
    @Test("The ID stays the same until a photo is added, edited or hidden, or its section changes")
    func keepsID() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        func photo(modifiedAt: Date) -> LibraryPhoto {
            LibraryPhoto(localId: "photo", mediaType: .image, mediaSubtypes: [], takenAt: day, modifiedAt: modifiedAt)
        }
        let original = photo(modifiedAt: day)
        let shown = GridPhotos([original], assets: PHFetchResult(), after: nil, today: day)
        func id(of photos: [LibraryPhoto], today: Date) -> UUID { GridPhotos(photos, assets: PHFetchResult(), after: shown, today: today).id }

        #expect(id(of: [original], today: day) == shown.id)
        for photos in [[original, original], [photo(modifiedAt: day + 1)], []] {
            #expect(id(of: photos, today: day) != shown.id)
        }
        #expect(id(of: [original], today: day + 86_400) != shown.id)
    }
}
