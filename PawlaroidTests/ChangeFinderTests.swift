import Photos
import Synchronization
import Testing
@testable import Pawlaroid

final class ChangeFinderTests {
    private static let modified = Date(timeIntervalSince1970: 1_796_600_400.1234)

    private let folder = URL.temporaryDirectory.appending(path: "ChangeFinderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let store: BackupStore
    private let api = FakeAssetAPI()
    private let library = FakeLibrary()

    init() throws {
        store = try BackupStore(folder: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("An unchanged library sends no requests, and PhotoKit is asked about it once")
    func unchanged() async throws {
        library.photos = [photo("b"), photo("a")]
        try await store.update([stored("a"), stored("b")])

        #expect(try await find() == [])
        #expect(try await find() == [])

        #expect(api.asked == [])
        #expect(library.askedForTypes == ["b", "a"])
        #expect(library.askedForCloudIds == ["b", "a"])
    }

    @Test("New and edited photos come back, newest first")
    func newAndEdited() async throws {
        library.photos = [photo("new"), photo("same"), photo("edited", modifiedAt: Self.modified + 60)]
        try await store.update([stored("same"), stored("edited")])
        api.assets = [stored("same"), stored("edited")]

        #expect(try await find() == ["new", "edited"])

        #expect(api.asked == [["cloud:new", "cloud:edited"]])
    }

    @Test("An edit asks PhotoKit for the photo's files again")
    func editedAgain() async throws {
        library.photos = [photo("a")]
        api.assets = [stored("a")]
        #expect(try await find() == [])

        library.photos = [photo("a", modifiedAt: Self.modified + 60)]
        library.fileTypes["a"] = [.photo, .fullSizePhoto]
        api.assets = [stored("a", modifiedAt: Self.modified + 60)]

        #expect(try await find() == ["a"])
    }

    @Test("A photo another device uploaded, even with a later date, doesn't come back, and the index then has it", arguments: [0, 60])
    func uploadedElsewhere(later: TimeInterval) async throws {
        library.photos = [photo("a")]
        let asset = stored("a", localId: "on the iPad", modifiedAt: Self.modified + later)
        api.assets = [asset]
        try await store.update([stored("a", files: [])])

        #expect(try await find() == [])
        #expect(try await find() == [])

        #expect(api.asked == [["cloud:a"]])
        #expect(try await store.assets(cloudIds: ["cloud:a"], localIds: []) == [asset])
    }

    @Test("Turning RAW alongside JPEG on brings back the photos whose RAW is missing")
    func rawTurnedOn() async throws {
        library.photos = [photo("raw"), photo("both"), photo("jpeg")]
        library.fileTypes = ["raw": [.photo, .alternatePhoto], "both": [.photo, .alternatePhoto]]
        api.assets = [stored("raw"), stored("both", files: ["photo", "alternatePhoto"]), stored("jpeg")]

        #expect(try await find(off: [.rawWithJpeg]) == [])
        #expect(try await find() == ["raw"])
    }

    @Test("A photo its settings skip doesn't come back, and nothing is asked about it")
    func skipped() async throws {
        library.photos = [photo("video", .video)]

        #expect(try await find(off: [.videos]) == [])

        #expect(api.asked == [])
        #expect(library.askedForTypes == [])
    }

    @Test("A lookup that fails keeps what earlier ones found")
    func failedLookup() async throws {
        library.photos = [photo("a"), photo("b"), photo("c")]
        api.failsAfter = 1
        let found = Mutex<[String]>([])

        await #expect(throws: APIError.unreachable) {
            try await self.finder(batchSize: 2).find(BackupSettings(off: [])) { photos in found.withLock { $0 += photos.map(\.localId) } }
        }

        #expect(found.withLock { $0 } == ["a", "b"])
        #expect(api.asked == [["cloud:a", "cloud:b"], ["cloud:c"]])
    }

    @Test("A photo with no cloud ID is looked up by its local ID, and comes back once it has one so that other devices find it")
    func noCloudId() async throws {
        library.photos = [photo("a")]
        library.cloudIds["a"] = .failure(PHPhotosError(.identifierNotFound))
        api.assets = [StoredAsset(id: 1, cloudId: nil, localId: "a", modifiedAt: Self.modified, files: [.init(type: "photo", sha256: "aa")])]
        #expect(try await find() == [])
        #expect(api.asked == [["a"]])

        library.cloudIds["a"] = nil
        #expect(try await find() == ["a"])

        #expect(api.asked == [["a"], ["cloud:a"]])
        #expect(library.askedForTypes == ["a"])
    }

    @Test("A photo with no file to back up yet is asked about again")
    func stillProcessing() async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photoProxy]
        #expect(try await find() == [])

        library.fileTypes["a"] = [.photo]
        #expect(try await find() == ["a"])
    }

    @Test("A photo whose cloud ID lookup fails waits for the next backup")
    func failedCloudId() async throws {
        library.photos = [photo("a"), photo("b")]
        library.cloudIds["a"] = .failure(PHPhotosError(.networkError))

        #expect(try await find() == ["b"])
        library.cloudIds["a"] = nil
        #expect(try await find() == ["a", "b"])
    }

    @Test("A photo whose missing files are already in the queue doesn't come back, unless it was edited since")
    func waiting() async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photo, .pairedVideo]
        let upload = try await queue("pairedVideo")

        #expect(try await find() == [])
        try await store.move(upload.id, to: .uploading)
        #expect(try await find() == [])
        #expect(api.asked == [])

        library.photos = [photo("a", modifiedAt: Self.modified + 60)]
        #expect(try await find() == ["a"])
    }

    @Test("A photo with a failed file comes back, even when the server has an earlier edit")
    func failed() async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photo, .fullSizePhoto]
        api.assets = [stored("a", files: ["photo", "fullSizePhoto"])]
        let upload = try await queue("fullSizePhoto")

        try await store.move(upload.id, to: .failed)

        #expect(try await find() == ["a"])
    }

    @Test("A photo with a file over the size limit waits until the limit is raised, a setting leaves the file out or it's edited")
    func tooLarge() async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photo, .pairedVideo]
        #expect(try await find() == ["a"])
        _ = try await store.add([
            Upload.File(takenAt: nil, modifiedAt: Self.modified, assetId: nil, type: "photo", sha256: "aa", size: 1, export: "photo"),
            Upload.File(takenAt: nil, modifiedAt: Self.modified, assetId: nil, type: "pairedVideo", sha256: "bb", size: 11, export: "video"),
        ], for: "a", as: .failed)

        #expect(try await find(BackupSettings(off: [], maxFileSize: 10)) == [])
        #expect(try await find(BackupSettings(off: [], maxFileSize: 11)) == ["a"])
        #expect(try await find(BackupSettings(off: [.livePhotoVideos], maxFileSize: 10)) == ["a"])
        library.photos = [photo("a", modifiedAt: Self.modified + 60)]
        #expect(try await find(BackupSettings(off: [], maxFileSize: 10)) == ["a"])
        #expect(try await find(BackupSettings(off: [], maxFileSize: 10)) == ["a"])
    }

    @Test("A photo cut off after the server heard about it comes back until its files are queued, even when the server has an earlier edit")
    func cutOff() async throws {
        library.photos = [photo("a"), photo("b")]
        api.assets = [stored("a"), stored("b")]
        try await store.startDescribing("a")

        #expect(try await find() == ["a"])
        #expect(try await find() == ["a"])

        _ = try await store.add([], for: "a")
        #expect(try await find() == [])
    }

    @Test("A photo whose newest edit the server is missing comes back, unless this device doesn't have that edit yet", arguments: [
        (false, 0, ["a"]), (true, 0, []), (nil, 0, []), (false, 60, []),
    ] as [(Bool?, TimeInterval, [String])])
    func missingEdit(isNewest: Bool?, later: TimeInterval, expected: [String]) async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photo, .fullSizePhoto]
        api.assets = [stored("a", modifiedAt: Self.modified + later, files: ["photo", "fullSizePhoto"], editIsNewest: isNewest)]

        #expect(try await find() == expected)
        #expect(try await find() == expected)
    }

    @Test("Turning edits back on brings back a photo whose stored edit is an older one")
    func editsTurnedOn() async throws {
        library.photos = [photo("a")]
        library.fileTypes["a"] = [.photo, .fullSizePhoto]
        api.assets = [stored("a", files: ["photo", "fullSizePhoto"], editIsNewest: false)]

        #expect(try await find(BackupSettings(off: [], edits: .original)) == [])
        #expect(try await find() == ["a"])
    }

    private func queue(_ type: String) async throws -> Upload {
        let file = Upload.File(takenAt: nil, assetId: 1, type: type, sha256: "aa", size: 1, export: "export")
        _ = try await store.add([file], for: "a", indexing: stored("a"))
        return try #require(try await store.nextUploads(limit: 1).first)
    }

    private func finder(batchSize: Int = 500) -> ChangeFinder {
        ChangeFinder(library: library, api: api, store: store, batchSize: batchSize)
    }

    private func find(off: [SettingKey] = []) async throws -> [String] { try await find(BackupSettings(off: off)) }

    private func find(_ settings: BackupSettings) async throws -> [String] {
        let found = Mutex<[String]>([])
        try await finder().find(settings) { photos in found.withLock { $0 += photos.map(\.localId) } }
        return found.withLock { $0 }
    }

    private func photo(_ localId: String, _ type: PHAssetMediaType = .image, modifiedAt: Date = modified) -> LibraryPhoto {
        LibraryPhoto(localId: localId, mediaType: type, mediaSubtypes: [], takenAt: nil, modifiedAt: modifiedAt)
    }

    private func stored(_ name: String, localId: String? = nil, modifiedAt: Date = modified, files: [String] = ["photo"], editIsNewest: Bool? = nil) -> StoredAsset {
        StoredAsset(
            id: name.hashValue, cloudId: "cloud:\(name)", localId: localId ?? name, modifiedAt: modifiedAt,
            files: files.map { .init(type: $0, sha256: "aa", isNewest: $0 == "fullSizePhoto" ? editIsNewest : nil) })
    }
}

/// A backup never calls it twice at once.
final class FakeLibrary: PhotoLibrary, @unchecked Sendable {
    var photos: [LibraryPhoto] = []
    /// A photo that isn't in here has one file, its picture.
    var fileTypes: [String: Set<PHAssetResourceType>] = [:]
    /// A photo that isn't in here has one made from its local ID.
    var cloudIds: [String: Result<String, any Error>] = [:]
    private(set) var askedForTypes: [String] = [], askedForCloudIds: [String] = []

    func photos(for settings: BackupSettings?) -> [LibraryPhoto] { photos }

    func cloudIdMappings(of localIds: [String]) -> [String: Result<String, any Error>] {
        askedForCloudIds += localIds
        return Dictionary(uniqueKeysWithValues: localIds.map { ($0, cloudIds[$0] ?? .success("cloud:\($0)")) })
    }

    func fileTypes(of localIds: [String]) -> [String: Set<PHAssetResourceType>] {
        askedForTypes += localIds
        return Dictionary(uniqueKeysWithValues: localIds.map { ($0, fileTypes[$0] ?? [.photo]) })
    }

    func asset(_ localId: String) -> PHAsset? { photos.contains { $0.localId == localId } ? FakeAsset(localId) : nil }
}

private final class FakeAssetAPI: AssetAPI, @unchecked Sendable {
    var assets: [StoredAsset] = [], failsAfter = Int.max
    private(set) var asked: [[String]] = []

    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset] {
        asked.append(cloudIds + localIds)
        if asked.count > failsAfter { throw APIError.unreachable }
        return assets.filter { $0.cloudId.map(cloudIds.contains) ?? localIds.contains($0.localId) }
    }

    func allAssets() async throws -> [StoredAsset] { [] }
    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset { throw APIError.unreachable }
}
