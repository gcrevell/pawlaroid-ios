import CryptoKit
import Photos
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import Pawlaroid

final class AssetExporterTests {
    let folder = URL.temporaryDirectory.appending(path: "AssetExporterTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let rules = BackupRules(settings: BackupSettings(sections: []))

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("A Live Photo gives two files, each with its own name, bytes and hash")
    func livePhoto() async throws {
        let manager = FakeResourceManager([
            .photo: [.piece("first "), .piece("second"), .end(nil)],
            .pairedVideo: [.piece("video"), .end(nil)],
        ])

        let files = try await AssetExporter(folder: folder, manager: manager).export(
            [FakeResource(.photo, "IMG_1.HEIC", .heic), FakeResource(.pairedVideo, "IMG_1.MOV", .quickTimeMovie), FakeResource(.adjustmentBasePhoto, "IMG_1.HEIC", .heic)],
            rules: rules
        )

        #expect(files.map(\.description.type) == [.photo, .pairedVideo])
        #expect(files.map(\.description.originalFilename) == ["IMG_1.HEIC", "IMG_1.MOV"])
        #expect(files.map(\.description.uti) == ["public.heic", "com.apple.quicktime-movie"])
        #expect(files.map(\.description.size) == [12, 5])
        for (file, text) in zip(files, ["first second", "video"]) {
            #expect(try Data(contentsOf: folder.appending(path: try #require(file.export))) == Data(text.utf8))
            #expect(file.description.sha256 == SHA256.hash(data: Data(text.utf8)).hex)
        }
        #expect(try Set(exports()) == Set(files.map(\.export)))
        #expect(try exports().count == 2)
        #expect(manager.log.withLock { $0.networkAllowed } == [true, true])
    }

    @Test("What has come from iCloud is a share of the whole photo, and goes back to none after it")
    func downloaded() async throws {
        let manager = FakeResourceManager([
            .photo: [.downloaded(0.5), .downloaded(1), .piece("photo"), .end(nil)], .pairedVideo: [.downloaded(0.5), .piece("video"), .end(nil)],
        ])
        let shares = Mutex<[Double]>([])

        _ = try await AssetExporter(folder: folder, manager: manager) { share in shares.withLock { $0.append(share) } }
            .export([FakeResource(.photo), FakeResource(.pairedVideo)], rules: rules)

        #expect(shares.withLock { $0 } == [0.25, 0.5, 0.75, 0])
    }

    @Test("A failure partway deletes the photo's files, and only a lost connection is worth another try", arguments: [
        (PHPhotosError(.networkError), true),
        (NSError(domain: "iCloud", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet)]), true),
        (PHPhotosError(.missingResource), false),
    ] as [(any Error, Bool)])
    func failure(error: any Error, lostConnection: Bool) async throws {
        let other = try await AssetExporter(folder: folder, manager: FakeResourceManager([.photo: [.piece("other"), .end(nil)]]))
            .export([FakeResource(.photo)], rules: rules)
        let manager = FakeResourceManager([.photo: [.piece("photo"), .end(nil)], .pairedVideo: [.piece("vid"), .end(error)]])

        let thrown = await #expect(throws: (any Error).self) {
            try await AssetExporter(folder: self.folder, manager: manager).export([FakeResource(.photo), FakeResource(.pairedVideo)], rules: self.rules)
        }

        #expect((thrown as? ExportError == .lostConnection) == lostConnection)
        if !lostConnection { #expect(thrown as? NSError == error as NSError) }
        #expect(try exports() == other.map(\.export))
    }

    @Test("Canceling the task stops the request and leaves nothing behind")
    func canceled() async throws {
        let manager = FakeResourceManager([.photo: [.piece("photo"), .end(nil)], .pairedVideo: [.piece("vid"), .cancelTask, .piece("eo")]])
        let task = Task { [folder, rules] in
            try await AssetExporter(folder: folder, manager: manager).export([FakeResource(.photo), FakeResource(.pairedVideo)], rules: rules)
        }
        manager.log.withLock { $0.cancelTask = task.cancel }

        await #expect(throws: CancellationError.self) { try await task.value }

        #expect(manager.log.withLock { $0.canceled } == [2])
        #expect(try exports() == [])
    }

    @Test("A write that fails, as on a full disk, stops the request and leaves nothing behind")
    func writeError() async throws {
        let manager = FakeResourceManager([.photo: [.piece("photo"), .breakFile(folder), .piece("more")]])

        await #expect(throws: CocoaError.self) {
            try await AssetExporter(folder: self.folder, manager: manager).export([FakeResource(.photo)], rules: self.rules)
        }

        #expect(manager.log.withLock { $0.canceled } == [1])
        #expect(try exports() == [])
    }

    private func exports() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }
}

final class FakeResource: PHAssetResource {
    private let fakeType: PHAssetResourceType, fakeFilename: String, fakeContentType: UTType

    init(_ type: PHAssetResourceType, _ filename: String = "IMG_1.HEIC", _ contentType: UTType = .heic) {
        (fakeType, fakeFilename, fakeContentType) = (type, filename, contentType)
    }

    override var type: PHAssetResourceType { fakeType }
    override var filename: String? { fakeFilename }
    override var contentType: UTType { fakeContentType }
    override var __dataSize: NSNumber? { 9 }
}

/// Plays each type's steps on a queue of its own, like PhotoKit. A request whose steps don't end never completes.
final class FakeResourceManager: PHAssetResourceManager, @unchecked Sendable {
    enum Step {
        case piece(String), downloaded(Double), end((any Error)?), cancelTask
        /// Makes the open file in the folder refuse writes.
        case breakFile(URL)
    }

    struct Log {
        var asked: [PHAssetResourceType] = []
        var networkAllowed: [Bool] = []
        var canceled: [PHAssetResourceDataRequestID] = []
        var cancelTask: (@Sendable () -> Void)?
    }

    let log = Mutex(Log())
    private let steps: [PHAssetResourceType: [Step]]
    private let queue = DispatchQueue(label: "FakeResourceManager")

    init(_ steps: [PHAssetResourceType: [Step]]) {
        self.steps = steps
    }

    override func requestData(
        for resource: PHAssetResource, options: PHAssetResourceRequestOptions?,
        dataReceivedHandler: @escaping (Data) -> Void, completionHandler: @escaping ((any Error)?) -> Void
    ) -> PHAssetResourceDataRequestID {
        let steps = steps[resource.type] ?? []
        nonisolated(unsafe) let (receive, complete, report) = (dataReceivedHandler, completionHandler, options?.progressHandler)
        queue.async { [self] in
            for step in steps {
                switch step {
                case .piece(let text): receive(Data(text.utf8))
                case .downloaded(let share): report?(share)
                case .end(let error): complete(error)
                case .cancelTask:
                    while log.withLock({ $0.cancelTask }) == nil { usleep(1000) }
                    log.withLock { $0.cancelTask }?()
                case .breakFile(let folder): Self.breakFile(in: folder)
                }
            }
        }
        return log.withLock {
            $0.asked.append(resource.type)
            $0.networkAllowed.append(options?.isNetworkAccessAllowed == true)
            return PHAssetResourceDataRequestID($0.networkAllowed.count)
        }
    }

    override func cancelDataRequest(_ requestID: PHAssetResourceDataRequestID) {
        log.withLock { $0.canceled.append(requestID) }
    }

    private static func breakFile(in folder: URL) {
        let readOnly = open("/dev/null", O_RDONLY)
        defer { close(readOnly) }
        for file in 0..<getdtablesize() where file != readOnly {
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(file, F_GETPATH, &path) == 0 else { continue }
            let name = String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if name.contains(folder.lastPathComponent) { dup2(readOnly, file) }
        }
    }
}
