import Photos
import Testing
@testable import Pawlaroid

final class KnownPhotoTests {
    private let folder = URL.temporaryDirectory.appending(path: "KnownPhotoTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let live = KnownPhoto(
        localId: "live", cloudId: "cloud:live", modifiedAt: Date(timeIntervalSince1970: 1_796_600_400.123456), fileTypes: [.photo, .pairedVideo])
    private let undated = KnownPhoto(localId: "undated", cloudId: nil, modifiedAt: nil, fileTypes: [])

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("What's known about a photo comes back exactly, and is still there after closing and opening")
    func remembered() async throws {
        try await BackupStore(folder: folder).remember([live, undated])

        let store = try BackupStore(folder: folder)

        #expect(try await store.knownPhotos(localIds: ["live", "undated", "unknown"]) == ["live": live, "undated": undated])
        #expect(try await store.knownPhotos(localIds: ["live"]) == ["live": live])
    }

    @Test("A newer answer about a photo replaces the last one, and a full sync keeps them all")
    func replaced() async throws {
        let store = try BackupStore(folder: folder)
        try await store.remember([live, undated])
        let edited = KnownPhoto(localId: "live", cloudId: "cloud:live", modifiedAt: .now, fileTypes: [.photo, .fullSizePhoto])

        try await store.remember([edited])
        try await store.replaceAll(with: [], at: .now)

        #expect(try await store.knownPhotos(localIds: ["live", "undated"]) == ["live": edited, "undated": undated])
    }
}
