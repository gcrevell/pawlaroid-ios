import CryptoKit
import Photos
import Synchronization
import Testing
@testable import Pawlaroid

final class PreparePhotoTests {
    let folder = URL.temporaryDirectory.appending(path: "PreparePhotoTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let store: BackupStore
    let rules = BackupRules(settings: BackupSettings(sections: []))
    private let photo = FakeAsset()

    init() throws {
        store = try BackupStore(folder: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("A new Live Photo queues both files, and the index knows the server has neither")
    func newLivePhoto() async throws {
        let api = FakeAssetAPI()

        #expect(try await prepare([.photo: "still", .pairedVideo: "video!"], api: api) == .queued)

        #expect(try await isCutOff() == false)
        let uploads = try await store.nextUploads(limit: 10).map(\.file)
        #expect(uploads.map(\.type) == ["photo", "pairedVideo"])
        #expect(uploads.map(\.sha256) == [hash("still"), hash("video!")])
        #expect(uploads.map(\.size) == [5, 6])
        #expect(uploads.map(\.assetId) == [7, 7])
        #expect(uploads.map(\.takenAt) == [photo.creationDate, photo.creationDate])
        #expect(exports() == Set(uploads.map(\.export)))
        #expect(try await indexed() == stored([:]))
        #expect(api.declared.map(\.cloudId) == ["cloud:1"])
    }

    @Test("One missing file of three is queued, and the other two go in the index and lose their exports")
    func oneMissing() async throws {
        let api = FakeAssetAPI(stored: [.photo: "same", .fullSizePhoto: "other"])

        #expect(try await prepare([.photo: "same", .fullSizePhoto: "same", .fullSizePhoto: "other"], api: api) == .queued)

        let uploads = try await store.nextUploads(limit: 10).map(\.file)
        #expect(uploads.map(\.type) == ["fullSizePhoto"])
        #expect(uploads.map(\.sha256) == [hash("same")])
        #expect(exports() == Set(uploads.map(\.export)))
        #expect(try await indexed() == stored([.photo: "same", .fullSizePhoto: "other"]))
    }

    @Test("With nothing missing, nothing is queued, the index has the photo, and an earlier failure is forgotten")
    func nothingMissing() async throws {
        _ = try await prepare([.photo: "still"], api: FakeAssetAPI(failure: tooLarge))

        #expect(try await prepare([.photo: "still"], api: FakeAssetAPI(stored: [.photo: "still"])) == .stored)

        #expect(try await state() == nil)
        #expect(exports() == [])
        #expect(try await indexed() == stored([.photo: "still"]))
    }

    @Test("A file over the size limit marks the photo failed until a later backup gets it through")
    func fileTooLarge() async throws {
        #expect(try await prepare([.photo: "still", .pairedVideo: "video"], api: FakeAssetAPI(failure: tooLarge)) == .failed)

        #expect(try await state() == .failed)
        let failed = try await store.uploads(localIds: [photo.localIdentifier])[photo.localIdentifier]
        #expect(failed?.map(\.file.modifiedAt) == [photo.modificationDate, photo.modificationDate])
        #expect(exports() == [])
        #expect(try await indexed() == nil)

        #expect(try await prepare([.photo: "still", .pairedVideo: "video"]) == .queued)
        #expect(try await state() == .queued)
    }

    @Test("A lost connection or a refusal leaves no exports, no queue rows and nothing in the index", arguments: [
        APIError.unreachable, .rejected(nil, status: 400),
    ])
    func describeFails(failure: APIError) async throws {
        await #expect(throws: failure) { try await self.prepare([.photo: "still"], api: FakeAssetAPI(failure: failure)) }

        #expect(try await isCutOff())
        try await expectNothingKept()
    }

    @Test("A photo canceled while the server answers isn't queued")
    func canceled() async throws {
        let api = FakeAssetAPI(cancelsTask: true)
        let preparePhoto = PreparePhoto(exporter: FakeExporter(folder: store.exports, files: [(.photo, "still")]), api: api, store: store)
        let task = Task { [photo, rules] in try await preparePhoto.run(photo, cloudId: nil, rules: rules) }

        await #expect(throws: CancellationError.self) { try await task.value }

        #expect(api.declared.count == 1)
        #expect(try await isCutOff())
        try await expectNothingKept()
    }

    @Test("An empty picture or video marks the photo failed, and nothing is sent", arguments: [
        [.photo: "", .pairedVideo: "video"], [.photo: "still", .pairedVideo: ""], [.fullSizePhoto: ""],
    ] as [KeyValuePairs<AssetDescription.FileType, String>])
    func emptyFile(files: KeyValuePairs<AssetDescription.FileType, String>) async throws {
        let api = FakeAssetAPI()

        #expect(try await prepare(files, api: api) == .failed)

        #expect(api.declared.isEmpty)
        #expect(try await state() == .failed)
        #expect(exports() == [])
        #expect(try await indexed() == nil)
    }

    @Test("With no files, or only an empty edit description, nothing is sent or stored, and an earlier failure is forgotten", arguments: [
        [:], [.adjustmentData: ""],
    ] as [KeyValuePairs<AssetDescription.FileType, String>])
    func nothingToBackUp(files: KeyValuePairs<AssetDescription.FileType, String>) async throws {
        _ = try await prepare([.photo: "still"], api: FakeAssetAPI(failure: tooLarge))
        let api = FakeAssetAPI()

        #expect(try await prepare(files, api: api) == .nothingToBackUp)

        #expect(api.declared.isEmpty)
        try await expectNothingKept()
    }

    @Test("An empty edit description is left out for good, and the photo's others are still queued")
    func emptyAdjustmentData() async throws {
        let api = FakeAssetAPI()
        let known = KnownPhoto(localId: photo.localIdentifier, cloudId: nil, modifiedAt: nil, fileTypes: [.photo, .adjustmentData])
        try await store.remember([known])

        #expect(try await prepare([.photo: "still", .adjustmentData: ""], api: api) == .queued)

        #expect(api.declared.first?.files.map(\.type) == [.photo])
        #expect(try await Set(store.nextUploads(limit: 10).map(\.file.export)) == exports())
        #expect(exports().count == 1)
        #expect(try await store.knownPhotos(localIds: [known.localId])[known.localId]?.fileTypes == [.photo])
    }

    @Test("Preparing a photo that's already waiting keeps the first export and deletes the second")
    func preparedTwice() async throws {
        _ = try await prepare([.photo: "still"])
        let first = exports()

        #expect(try await prepare([.photo: "still"]) == .queued)

        #expect(exports() == first)
        #expect(try await store.nextUploads(limit: 10).map(\.file.export) == Array(first))
    }

    @Test("When the index can't be written, nothing is queued either")
    func storeFails() async throws {
        try SQLiteDatabase(file: folder.appending(path: "backup.sqlite")).run("DROP TABLE stored_assets")

        await #expect(throws: SQLiteError.self) { try await self.prepare([.photo: "still"]) }

        #expect(try await state() == nil)
        #expect(exports() == [])
    }

    @Test("The description has the photo's details")
    func details() async throws {
        let api = FakeAssetAPI()
        let video = FakeAsset(type: .video, duration: 1.2345, location: .init(latitude: 41.5, longitude: -87.25))

        _ = try await prepare([.fullSizeVideo: "edit"], of: video, api: api)

        let sent = try #require(api.declared.first)
        #expect(sent.localId == "A/L0/001")
        #expect(sent.originalFilename == "IMG_1.HEIC")
        #expect(sent.mediaType == .video)
        #expect(sent.durationMs == 1235)
        #expect(sent.location?.latitude == 41.5)
        #expect(sent.location?.longitude == -87.25)
        #expect(sent.takenAt == video.creationDate)
        #expect(sent.modifiedAt == video.modificationDate)
        #expect(sent.width == 4032)
        #expect(sent.height == 3024)
        #expect(sent.favorite && !sent.hidden)
    }

    @Test("A place, date or length the server would refuse goes out as null", arguments: [
        (.init(latitude: .nan, longitude: 0), -62_135_596_801),
        (.init(latitude: 91, longitude: 0), 253_402_300_800),
        (kCLLocationCoordinate2DInvalid, .nan),
    ] as [(CLLocationCoordinate2D, Double)])
    func refusedDetails(place: CLLocationCoordinate2D, seconds: Double) async throws {
        let api = FakeAssetAPI()
        let date = Date(timeIntervalSince1970: seconds)

        _ = try await prepare([.photo: "still"], of: FakeAsset(date: date, duration: .nan, location: place), api: api)

        let sent = try #require(api.declared.first)
        #expect(sent.location == nil)
        #expect(sent.takenAt == nil)
        #expect(sent.modifiedAt == nil)
        #expect(sent.durationMs == nil)
    }

    private let tooLarge = APIError.rejected("IMG_1.HEIC is bigger than this server allows.", status: 413, code: "file_too_large")

    private func prepare(
        _ files: KeyValuePairs<AssetDescription.FileType, String>, of asset: FakeAsset? = nil, api: FakeAssetAPI = FakeAssetAPI()
    ) async throws -> PreparePhoto.Outcome {
        let exporter = FakeExporter(folder: store.exports, files: files.map { ($0.key, $0.value) })
        return try await PreparePhoto(exporter: exporter, api: api, store: store).run(asset ?? photo, cloudId: "cloud:1", rules: rules)
    }

    private func expectNothingKept() async throws {
        #expect(try await state() == nil)
        #expect(try await indexed() == nil)
        #expect(exports() == [])
    }

    private func isCutOff() async throws -> Bool {
        try await !store.cutOffPhotos(localIds: [photo.localIdentifier]).isEmpty
    }

    private func state() async throws -> Upload.State? {
        try await store.uploadStates(localIds: [photo.localIdentifier])[photo.localIdentifier]
    }

    private func indexed() async throws -> StoredAsset? {
        try await store.assets(cloudIds: ["cloud:1"], localIds: [photo.localIdentifier]).first
    }

    private func stored(_ files: KeyValuePairs<AssetDescription.FileType, String>) -> StoredAsset {
        StoredAsset(
            id: 7, cloudId: "cloud:1", localId: photo.localIdentifier, modifiedAt: photo.modificationDate,
            files: files.map { .init(type: $0.key.rawValue, sha256: hash($0.value), isNewest: true) }
        )
    }

    private func exports() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: store.exports.path)) ?? [])
    }
}

private func hash(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

final class FakeAsset: PHAsset, @unchecked Sendable {
    private final class Metadata: PHAssetExtendedMetadata, @unchecked Sendable {
        override var originalFilename: String? { "IMG_1.HEIC" }
    }

    private let localId: String, type: PHAssetMediaType, date: Date, length: TimeInterval, place: CLLocationCoordinate2D?

    init(
        _ localId: String = "A/L0/001", type: PHAssetMediaType = .image, date: Date = Date(timeIntervalSince1970: 1_796_602_800),
        duration: TimeInterval = 0, location: CLLocationCoordinate2D? = nil
    ) {
        (self.localId, self.type, self.date, length, place) = (localId, type, date, duration, location)
    }

    override var localIdentifier: String { localId }
    override var mediaType: PHAssetMediaType { type }
    override var mediaSubtypes: PHAssetMediaSubtype { [] }
    override var burstIdentifier: String? { nil }
    override var burstSelectionTypes: PHAssetBurstSelectionType { [] }
    override var representsBurst: Bool { false }
    override var creationDate: Date? { date }
    override var modificationDate: Date? { date + 60 }
    override var location: CLLocation? { place.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) } }
    override var pixelWidth: Int { 4032 }
    override var pixelHeight: Int { 3024 }
    override var duration: TimeInterval { length }
    override var isFavorite: Bool { true }
    override var isHidden: Bool { false }
    override var extendedMetadata: PHAssetExtendedMetadata { Metadata() }
}

private final class FakeExporter: PhotoExporter {
    private let folder: URL, files: [(type: AssetDescription.FileType, text: String)]

    init(folder: URL, files: [(type: AssetDescription.FileType, text: String)]) {
        (self.folder, self.files) = (folder, files)
    }

    func export(_ asset: PHAsset, rules: BackupRules) async throws -> [ExportedFile] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try files.map { type, text in
            let name = UUID().uuidString, bytes = Data(text.utf8)
            try bytes.write(to: folder.appending(path: name))
            return ExportedFile(export: name, description: .init(
                type: type, originalFilename: "FullSizeRender.heic", uti: "public.heic", size: bytes.count, sha256: SHA256.hash(data: bytes)
            ))
        }
    }

    func delete(_ exports: some Sequence<String>) {
        AssetExporter(folder: folder).delete(exports)
    }
}

/// Has the `stored` files already, and is missing the rest.
private final class FakeAssetAPI: AssetAPI {
    private let stored: KeyValuePairs<AssetDescription.FileType, String>, failure: APIError?, cancelsTask: Bool
    private let sent = Mutex<[AssetDescription]>([])

    init(stored: KeyValuePairs<AssetDescription.FileType, String> = [:], failure: APIError? = nil, cancelsTask: Bool = false) {
        (self.stored, self.failure, self.cancelsTask) = (stored, failure, cancelsTask)
    }

    var declared: [AssetDescription] { sent.withLock { $0 } }

    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset] { [] }

    func allAssets() async throws -> [StoredAsset] { [] }

    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset {
        sent.withLock { $0.append(asset) }
        if let failure { throw failure }
        if cancelsTask { withUnsafeCurrentTask { $0?.cancel() } }
        let missing = asset.files.filter { file in !stored.contains { $0.key == file.type && hash($0.value) == file.sha256 } }
        return DeclaredAsset(id: 7, missing: missing.map { .init(type: $0.type, sha256: $0.sha256) })
    }
}
