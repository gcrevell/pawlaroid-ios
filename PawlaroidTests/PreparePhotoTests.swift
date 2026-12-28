import CryptoKit
import Photos
import Synchronization
import Testing
@testable import Pawlaroid

final class PreparePhotoTests {
    typealias Files = KeyValuePairs<AssetDescription.FileType, String>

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

    @Test("Marking a photo as a favorite describes all of its files, but exports at most the edit's description", arguments: [
        ([.photo: "still"], []), ([.photo: "still", .fullSizePhoto: "edit", .adjustmentData: "crop"], [.adjustmentData]),
    ] as [(Files, [PHAssetResourceType])])
    func favorite(files: Files, exported: [PHAssetResourceType]) async throws {
        let change = try await change(from: files, to: files)

        #expect(change.outcome == .stored)
        #expect(change.exported == exported)
        #expect(change.described == hashes(files))
        #expect(try await state() == nil)
        #expect(exports() == [])
        #expect(try await indexed() == stored(files))
    }

    @Test("A second edit of a Live Photo uploads both edited halves, and exports neither original")
    func secondEdit() async throws {
        let second: Files = [
            .photo: "still", .pairedVideo: "video", .fullSizePhoto: "edit 2", .fullSizePairedVideo: "edited video 2", .adjustmentData: "crop 2",
        ]

        let change = try await change(
            from: [.photo: "still", .pairedVideo: "video", .fullSizePhoto: "edit", .fullSizePairedVideo: "edited video", .adjustmentData: "crop"],
            to: second)

        #expect(change.outcome == .queued)
        #expect(change.exported == [.adjustmentData, .fullSizePhoto, .fullSizePairedVideo])
        #expect(change.described == hashes(second))
        #expect(try await store.nextUploads(limit: 10).map(\.file.sha256) == second.dropFirst(2).map { hash($0.value) })
    }

    @Test("A revert describes only the original, and exports nothing the server has")
    func revert() async throws {
        let change = try await change(from: [.photo: "still", .fullSizePhoto: "edit", .adjustmentData: "crop"], to: [.photo: "still"])

        #expect(change.outcome == .stored)
        #expect(change.exported == [])
        #expect(change.described == hashes([.photo: "still"]))
    }

    @Test("A revert under Just the edit uploads the original again")
    func revertUnderJustTheEdit() async throws {
        let change = try await change(
            from: [.fullSizePhoto: "edit", .adjustmentData: "crop"], to: [.photo: "still"], settings: BackupSettings(off: [], edits: .edit))

        #expect(change.outcome == .queued)
        #expect(change.described == hashes([.photo: "still"]))
        #expect(try await store.nextUploads(limit: 10).map(\.file.type) == ["photo"])
    }

    @Test("With several edits stored and none known to be the newest, or one still waiting, the edited files are exported")
    func unsureWhichEdit() async throws {
        let photoNow: Files = [.photo: "still", .fullSizePhoto: "edit 2", .adjustmentData: "crop 2"]
        let several = try await change(
            from: [.photo: "still", .fullSizePhoto: "edit", .fullSizePhoto: "edit 2", .adjustmentData: "crop", .adjustmentData: "crop 2"], to: photoNow)
        #expect(several.outcome == .stored)
        #expect(several.exported == [.adjustmentData, .fullSizePhoto])
        let sure = try await change(from: photoNow, older: [.fullSizePhoto: "edit", .adjustmentData: "crop"], to: photoNow)
        #expect(sure.exported == [.adjustmentData])

        let file = Upload.File(takenAt: nil, assetId: 7, type: "fullSizePhoto", sha256: hash("edit 2"), size: 6, export: "waiting")
        _ = try await store.add([file], for: photo.localIdentifier)
        let waiting = try await change(from: [.photo: "still", .fullSizePhoto: "edit", .adjustmentData: "crop 2"], to: photoNow)
        #expect(waiting.exported.contains(.fullSizePhoto))
        #expect(try await store.nextUploads(limit: 10).map(\.file.export) == ["waiting"])
    }

    @Test("When only part of the last edit was uploaded, the rest is, and an earlier edit's file isn't taken for it", arguments: [
        ([:], [.photo: "still", .fullSizePhoto: "edit", .adjustmentData: "crop", .adjustmentData: "crop 2"]),
        ([:], [
            .photo: "still", .fullSizePhoto: "edit", .fullSizePairedVideo: "edited video", .adjustmentData: "crop",
            .fullSizePhoto: "edit 2", .adjustmentData: "crop 2",
        ]),
        ([.fullSizePhoto: "edit"], [.photo: "still", .adjustmentData: "crop 2"]),
        ([.fullSizePairedVideo: "edited video"], [.photo: "still", .fullSizePhoto: "edit 2", .adjustmentData: "crop 2"]),
    ] as [(Files, Files)])
    func partOfAnEdit(older: Files, before: Files) async throws {
        let now: Files = [.photo: "still", .fullSizePhoto: "edit 2", .fullSizePairedVideo: "edited video 2", .adjustmentData: "crop 2"]

        let change = try await change(from: before, older: older, to: now)

        #expect(change.described == hashes(now))
        #expect(try await store.nextUploads(limit: 10).map(\.file.sha256).contains(hash("edited video 2")))
    }

    @Test("A stored file the server turns out not to have is exported after all")
    func indexOutOfDate() async throws {
        let files: Files = [.photo: "still", .pairedVideo: "video"]

        #expect(try await change(from: files, to: files, api: FakeAssetAPI(stored: [.pairedVideo: "video"])).outcome == .queued)
        #expect(try await store.nextUploads(limit: 10).map(\.file.type) == ["photo"])
        #expect(exports().count == 1)
    }

    @Test("When a stored photo is refused, all of its files are marked failed")
    func storedPhotoFails() async throws {
        let files: Files = [.photo: "still", .pairedVideo: "video"]
        #expect(try await change(from: files, to: files, api: FakeAssetAPI(failure: tooLarge)).outcome == .failed)
        #expect(try await store.uploads(localIds: [photo.localIdentifier])[photo.localIdentifier]?.map(\.state) == [.failed, .failed])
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

    /// Prepares the photo with the real exporter, after the index and the server got both. The server says which files are newest if some are older.
    private func change(
        from before: Files, older: Files = [:], to after: Files, settings: BackupSettings = BackupSettings(sections: []), api: FakeAssetAPI? = nil
    ) async throws -> (outcome: PreparePhoto.Outcome, exported: [PHAssetResourceType], described: [[String]]) {
        try await store.update([StoredAsset(
            id: 7, cloudId: "cloud:1", localId: photo.localIdentifier, modifiedAt: photo.modificationDate.map { $0 - 60 },
            files: older.map { .init(type: $0.key.rawValue, sha256: hash($0.value), isNewest: false) }
                + before.map { .init(type: $0.key.rawValue, sha256: hash($0.value), isNewest: older.isEmpty ? nil : true) })])
        let api = api ?? FakeAssetAPI(stored: before, older: older)
        let resources = after.compactMap { file in ResourceExporter.types.first { AssetDescription.FileType($0) == file.key }.map { ($0, file.value) } }
        let exporter = ResourceExporter(folder: store.exports, resources: resources)
        let outcome = try await PreparePhoto(exporter: exporter, api: api, store: store)
            .run(photo, cloudId: "cloud:1", rules: BackupRules(settings: settings))
        return (outcome, exporter.manager.log.withLock { $0.asked }, api.declared.last?.files.map { [$0.type.rawValue, $0.sha256] } ?? [])
    }

    private func hashes(_ files: Files) -> [[String]] { files.map { [$0.key.rawValue, hash($0.value)] } }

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
    SHA256.hash(data: Data(text.utf8)).hex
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

    func export(_ asset: PHAsset, rules: BackupRules, stored: [StoredAsset.File]) async throws -> [ExportedFile] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try files.map { type, text in
            let name = UUID().uuidString, bytes = Data(text.utf8)
            try bytes.write(to: folder.appending(path: name))
            return ExportedFile(export: name, description: .init(
                type: type, originalFilename: "FullSizeRender.heic", uti: "public.heic", size: bytes.count, sha256: hash(text)
            ))
        }
    }

    func delete(_ exports: some Sequence<String>) {
        AssetExporter(folder: folder).delete(exports)
    }
}

/// The real exporter, with resources PhotoKit doesn't have.
private struct ResourceExporter: PhotoExporter {
    static let types: [PHAssetResourceType] = [
        .photo, .video, .pairedVideo, .alternatePhoto, .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo, .adjustmentData,
    ]

    let folder: URL
    let resources: [(type: PHAssetResourceType, text: String)]
    let manager: FakeResourceManager

    init(folder: URL, resources: [(type: PHAssetResourceType, text: String)]) {
        (self.folder, self.resources) = (folder, resources)
        manager = FakeResourceManager(Dictionary(uniqueKeysWithValues: resources.map { ($0.type, [.piece($0.text), .end(nil)]) }))
    }

    func export(_ asset: PHAsset, rules: BackupRules, stored: [StoredAsset.File]) async throws -> [ExportedFile] {
        try await AssetExporter(folder: folder, manager: manager).export(resources.map { FakeResource($0.type) }, rules: rules, stored: stored)
    }

    func delete(_ exports: some Sequence<String>) { AssetExporter(folder: folder).delete(exports) }
}

/// Has the `stored` files already, and is missing the rest.
private final class FakeAssetAPI: AssetAPI {
    private let stored: [(key: AssetDescription.FileType, value: String)], failure: APIError?, cancelsTask: Bool
    private let sent = Mutex<[AssetDescription]>([])

    init(stored: PreparePhotoTests.Files = [:], older: PreparePhotoTests.Files = [:], failure: APIError? = nil, cancelsTask: Bool = false) {
        (self.stored, self.failure, self.cancelsTask) = (Array(stored) + Array(older), failure, cancelsTask)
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
