import CryptoKit
import Photos
import Synchronization
import Testing
@testable import Pawlaroid

@Suite(.timeLimit(.minutes(1)))
final class BackupPassTests {
    private let phone = try! FakePhone()

    @Test("The steps run in order, and the files are handed to iOS")
    func order() async throws {
        phone.library.photos = [.made("new"), .made("old")]

        try await phone.pass().run()

        #expect(phone.steps == ["settings", "all assets", "look up", "export new", "describe new", "export old", "describe old"])
        try await phone.wait { self.phone.server.requests.count == 2 }
    }

    @Test("A full sync runs only when it's due")
    func fullSync() async throws {
        try await phone.store.replaceAll(with: [], at: .now - 6 * 24 * 3600)
        try await phone.pass().run()
        #expect(phone.steps == ["settings"])

        try await phone.store.replaceAll(with: [], at: .now - 8 * 24 * 3600)
        try await phone.pass().run()
        #expect(phone.steps == ["settings", "settings", "all assets"])
    }

    @Test("Preparing pauses at each limit, and goes on after an upload finishes", arguments: [(files: 2, bytes: 1000), (files: 100, bytes: 10)])
    func limits(limit: (files: Int, bytes: Int)) async throws {
        phone.library.photos = ["1", "2", "3"].map { .made($0) }
        var pass = phone.pass()
        pass.maxWaiting = limit
        let run = Task { [pass] in try await pass.run() }

        try await phone.wait { try await self.phone.store.waitingExports().count == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!phone.steps.contains("export 3"))

        let upload = try #require(try await phone.store.uploading().first)
        try await phone.store.move(upload.id, to: .uploaded)
        try await run.value
        #expect(phone.steps.contains("export 3"))
    }

    @Test("A backup that's paused at a limit can be canceled")
    func canceledWhilePaused() async throws {
        phone.library.photos = [.made("1"), .made("2")]
        var pass = phone.pass()
        pass.maxWaiting.files = 1
        let run = Task { [pass] in try await pass.run() }
        try await phone.wait { try await self.phone.store.waitingExports().count == 1 }

        run.cancel()

        await #expect(throws: CancellationError.self) { try await run.value }
    }

    @Test("One photo that fails doesn't stop the others", arguments: [
        ExportError.lostConnection, APIError.rejected(nil, status: 400), APIError.server(nil, status: 500),
    ] as [any Error & Sendable])
    func onePhotoFails(error: any Error & Sendable) async throws {
        phone.library.photos = [.made("bad"), .made("good")]
        phone.failures["bad"] = error

        try await phone.pass().run()

        #expect(phone.steps.suffix(2) == ["export good", "describe good"])
    }

    @Test("What would fail for every photo ends the backup", arguments: [
        APIError.unreachable, APIError.unauthorized(nil), CocoaError(.fileWriteOutOfSpace),
    ] as [any Error & Sendable])
    func everyPhotoFails(error: any Error & Sendable) async throws {
        phone.library.photos = [.made("bad"), .made("good")]
        phone.failures["bad"] = error

        await #expect(throws: (any Error).self) { try await self.phone.pass().run() }

        #expect(!phone.steps.contains("export good"))
    }

    @Test("Exports the queue doesn't know about are deleted, and the ones it's waiting to upload stay")
    func unusedExports() async throws {
        try FileManager.default.createDirectory(at: phone.store.exports, withIntermediateDirectories: true)
        for name in ["left behind", "waiting"] { try Data().write(to: phone.store.exports.appending(path: name)) }
        _ = try await phone.store.add([.init(takenAt: nil, assetId: 7, type: "photo", sha256: "aa", size: 1, export: "waiting")], for: "a")

        try await phone.pass().run()

        #expect(try FileManager.default.contentsOfDirectory(atPath: phone.store.exports.path) == ["waiting"])
    }
}

extension LibraryPhoto {
    static func made(_ localId: String) -> LibraryPhoto {
        LibraryPhoto(localId: localId, mediaType: .image, mediaSubtypes: [], takenAt: nil, modifiedAt: FakeAsset().modificationDate)
    }
}

/// Everything a backup talks to. The server has no photos yet, and never answers an upload unless it's given another `server`.
final class FakePhone: AssetAPI, SettingsAPI, PhotoExporter, @unchecked Sendable {
    let store: BackupStore
    let library = FakeLibrary()
    let server: StubServer
    let sessionStore = FakeUploadSessionStore()
    /// By the photo whose export or description fails.
    var failures: [String: any Error] = [:]
    var settingsFailure: APIError?
    var duringSettings: @MainActor () async throws -> Void = {}
    /// Gets the photo's local ID.
    var duringExport: @MainActor (String) async -> Void = { _ in }
    let folder = URL.temporaryDirectory.appending(path: "FakePhone-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let log = Mutex<[String]>([])

    init(server: StubServer = StubServer(hanging: true)) throws {
        self.server = server
        store = try BackupStore(folder: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    var steps: [String] { log.withLock { $0 } }

    func pass() -> BackupPass {
        let uploads = UploadSession(store: store, sessionStore: sessionStore, configuration: server.configuration) { _ in }
        return BackupPass(library: library, exporter: self, api: self, store: store, uploads: uploads)
    }

    nonisolated(nonsending) func wait(until isTrue: () async throws -> Bool) async throws {
        while try await !isTrue() { try await Task.sleep(for: .milliseconds(1)) }
    }

    func settings() async throws -> BackupSettings {
        did("settings")
        try await duringSettings()
        if let settingsFailure { throw settingsFailure }
        return BackupSettings(off: [])
    }

    func allAssets() async throws -> [StoredAsset] {
        did("all assets")
        return []
    }

    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset] {
        did("look up")
        return []
    }

    func export(_ asset: PHAsset, rules: BackupRules, stored: [StoredAsset.File]) async throws -> [ExportedFile] {
        let localId = asset.localIdentifier, name = UUID().uuidString
        did("export \(localId)")
        await duringExport(localId)
        if let failure = failures[localId], !(failure is APIError) { throw failure }
        try FileManager.default.createDirectory(at: store.exports, withIntermediateDirectories: true)
        try Data("bytes".utf8).write(to: store.exports.appending(path: name))
        return [ExportedFile(export: name, description: .init(
            type: .photo, originalFilename: "IMG_1.HEIC", uti: "public.heic", size: 5, sha256: SHA256.hash(data: Data(localId.utf8)).hex))]
    }

    func delete(_ exports: some Sequence<String>) { AssetExporter(folder: store.exports).delete(exports) }

    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset {
        did("describe \(asset.localId)")
        if let failure = failures[asset.localId] { throw failure }
        return DeclaredAsset(id: abs(asset.localId.hashValue), missing: asset.files.map { .init(type: $0.type, sha256: $0.sha256) })
    }

    func me() async throws -> User { throw APIError.unreachable }
    func save(_ value: SettingValue, for key: SettingKey) async throws -> BackupSettings { throw APIError.unreachable }

    private func did(_ step: String) { log.withLock { $0.append(step) } }
}
