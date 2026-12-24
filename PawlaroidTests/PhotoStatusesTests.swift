import Photos
import Synchronization
import Testing
import UIKit
@testable import Pawlaroid

@MainActor
final class PhotoStatusesTests {
    private let folder = URL.temporaryDirectory.appending(path: "PhotoStatusesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let store: BackupStore
    private let statuses = PhotoStatuses()
    private let progress = UploadProgress()
    private let asked = Mutex<[[String]]>([])
    private let unanswered = Mutex<Set<String>>([])
    private let beach = PhotoCell(), dog = PhotoCell()
    private var following: Task<Void, Never>?
    private var photos = GridPhotos.made(1200)
    private var uploadedMonths: [Int] = []

    init() throws {
        store = try BackupStore(folder: folder)
        beach.photo = FakePhoto("beach")
        dog.photo = FakePhoto("dog")
        statuses.cells = { [beach, dog] in [beach, dog] }
    }

    isolated deinit {
        following?.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("A change to one photo looks up only that one", .timeLimit(.minutes(1)))
    func oneChange() async throws {
        follow()
        try await until { self.beach.status == .queued && self.dog.status == .queued }

        _ = try await store.add([file], for: "beach", as: .failed)
        try await until { self.beach.status == .failed }
        _ = try await store.add([], for: "beach")
        try await until { self.beach.status == .queued }

        #expect(dog.status == .queued)
        #expect(asked.withLock { $0 } == [["beach", "dog"], ["beach"]])
    }

    @Test("A cell that moved to another photo during the lookup doesn't show the first one's status", .timeLimit(.minutes(1)))
    func reusedDuringLookup() async throws {
        try await store.update([StoredAsset(
            id: 1, cloudId: nil, localId: "beach", modifiedAt: FakePhoto.modified, files: [.init(type: "photo", sha256: "aa")])])
        let answer = DispatchSemaphore(value: 0)
        follow { answer.wait() }
        try await until { self.asked.withLock { !$0.isEmpty } }

        beach.prepareForReuse()
        beach.photo = FakePhoto("cat")
        answer.signal()
        try await until { self.statuses[FakePhoto("beach")] != nil }
        #expect(statuses[FakePhoto("beach")] == .uploaded)
        #expect(beach.status == nil)

        answer.signal()
        statuses.lookUpNewCells()
        try await until { self.beach.status == .queued }
    }

    @Test("A photo off the screen is looked up when it comes back, and only if it changed", .timeLimit(.minutes(1)))
    func offScreen() async throws {
        follow()
        try await until { self.dog.status == .queued }
        statuses.cells = { [] }

        _ = try await store.add([file], for: "dog", as: .failed)
        try await Task.sleep(for: .milliseconds(300))
        #expect(statuses[FakePhoto("dog")] == .queued)

        statuses.cells = { [beach, dog] in [beach, dog] }
        statuses.lookUpNewCells()
        try await until { self.dog.status == .failed }
        #expect(asked.withLock { $0 } == [["beach", "dog"]])
    }

    @Test("A photo PhotoKit gave no answer for is tried again on the next scroll, and not before", .timeLimit(.minutes(1)))
    func noAnswer() async throws {
        unanswered.withLock { $0 = ["beach"] }
        follow()
        try await until { self.dog.status == .queued }
        unanswered.withLock { $0 = [] }
        try await Task.sleep(for: .milliseconds(300))
        #expect(beach.status == nil)
        #expect(asked.withLock { $0 } == [["beach", "dog"]])

        statuses.lookUpNewCells()
        try await until { self.beach.status == .queued }
        #expect(asked.withLock { $0 } == [["beach", "dog"], ["beach"]])
    }

    @Test("When the store can't be read, the badges stay, and the next scroll tries again", .timeLimit(.minutes(1)))
    func storeError() async throws {
        follow()
        try await until { self.beach.status == .queued && self.dog.status == .queued }
        let database = try SQLiteDatabase(file: folder.appending(path: "backup.sqlite"))
        try database.run("ALTER TABLE stored_assets RENAME TO away")

        statuses.lookAgain()
        try await until { self.asked.withLock { $0.count } == 2 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(beach.status == .queued && dog.status == .queued)
        #expect(asked.withLock { $0.count } == 2)

        try database.run("ALTER TABLE away RENAME TO stored_assets")
        try database.run("INSERT INTO uploads (local_id, asset_id, type, sha256, size, export, state) VALUES ('dog', 7, 'photo', 'aa', 1, 'export', 3)")
        statuses.lookUpNewCells()
        try await until { self.dog.status == .failed }
    }

    @Test("Many changes at once take few lookups", .timeLimit(.minutes(1)))
    func busyQueue() async throws {
        follow()
        try await until { self.dog.status == .queued }

        for _ in 0..<200 { try await store.update([]) }
        _ = try await store.add([file], for: "dog", as: .failed)
        try await until { self.dog.status == .failed }

        #expect(asked.withLock { $0.count } < 50)
    }

    @Test("Bytes sent reach the photo's cell without reading the store, and the check waits for the answer", .timeLimit(.minutes(1)))
    func bytesSent() async throws {
        _ = try await store.add([file], for: "beach")
        let id = try #require(try await store.nextUploads(limit: 1).first?.id)
        try await store.move(id, to: .uploading)
        follow()
        try await until { self.beach.percent == 0 && self.dog.status == .queued }
        let upload = try #require(try await store.upload(id))
        let database = try SQLiteDatabase(file: folder.appending(path: "backup.sqlite"))
        try database.run("ALTER TABLE uploads RENAME TO away")

        for bytes in [429, 1000] {
            progress.record(upload, bytes: bytes)
            try await until { self.beach.percent == bytes / 10 }
        }
        #expect(beach.accessibilityValue == "uploading, 100%")
        #expect(dog.accessibilityValue == "queued")

        try database.run("ALTER TABLE away RENAME TO uploads")
        try await store.move(id, to: .uploaded)
        progress.forget(upload)
        while beach.status == .uploading {
            #expect(beach.percent == 100)
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(beach.accessibilityValue == "uploaded")
    }

    @Test("A finished file's photo stays at 100% until the lookup ends, even when it finished with the page hidden", .timeLimit(.minutes(1)), arguments: [false, true])
    func slowLookup(isHidden: Bool) async throws {
        _ = try await store.add([file], for: "beach")
        let id = try #require(try await store.nextUploads(limit: 1).first?.id)
        try await store.move(id, to: .uploading)
        let answer = DispatchSemaphore(value: 0)
        follow { answer.wait() }
        answer.signal()
        let upload = try #require(try await store.upload(id))
        progress.record(upload, bytes: 1000)
        try await until { self.beach.percent == 100 }

        if isHidden {
            following?.cancel()
            await following?.value
        }
        try await store.move(id, to: .uploaded)
        progress.forget(upload)
        if isHidden { follow { answer.wait() } }
        try await until { self.asked.withLock { $0.count } == 2 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(beach.accessibilityValue == "uploading, 100%")

        answer.signal()
        try await until { self.beach.accessibilityValue == "uploaded" }
    }

    @Test("The timeline shows what the local IDs tell before PhotoKit finds the cloud IDs, and more after each chunk", .timeLimit(.minutes(1)))
    func timeline() async throws {
        let answer = DispatchSemaphore(value: 0)
        try await followStored { answer.wait() }
        let following = Task { await followTimeline() }
        try await until { self.asked.withLock { $0.count } == 1 }
        #expect(uploadedMonths == [1])

        answer.signal()
        try await until { self.asked.withLock { $0.count } == 2 }
        #expect(uploadedMonths == [1, 2])

        photos = .made(1300)
        for _ in 0..<2 { answer.signal() }
        await following.value
        #expect(uploadedMonths == [1, 2, 3, 3])
        #expect(asked.withLock { $0.flatMap(\.self) } == (1..<1300).map(String.init))

        await followTimeline()
        #expect(uploadedMonths == [1, 2, 3, 3, 3])
        #expect(asked.withLock { $0.count } == 3)
    }

    @Test("Canceling the timeline stops it after the chunk it's on, and leaves what was shown", .timeLimit(.minutes(1)))
    func cancelTimeline() async throws {
        let answer = DispatchSemaphore(value: 0)
        try await followStored { answer.wait() }
        let following = Task { await followTimeline() }
        try await until { self.asked.withLock { $0.count } == 1 }

        following.cancel()
        answer.signal()
        await following.value
        #expect(uploadedMonths == [1])
        #expect(asked.withLock { $0.count } == 1)
    }

    @Test("The timeline stops when the grid goes away", .timeLimit(.minutes(1)))
    func gridGoesAway() async throws {
        let answer = DispatchSemaphore(value: 0)
        try await followStored { answer.wait() }
        var grid: PhotoGridController? = PhotoGridController(statuses: statuses)
        grid?.show(photos, top: UIListContentConfiguration.cell())
        try await until { self.asked.withLock { $0.count } == 1 }

        weak let shown = grid
        grid = nil
        try await until { shown == nil }
        for _ in 0..<3 { answer.signal() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked.withLock { $0.count } == 1)
    }

    @Test("A photo PhotoKit gave no cloud ID for is asked for again the next time", .timeLimit(.minutes(1)))
    func noCloudId() async throws {
        unanswered.withLock { $0 = ["150"] }
        try await followStored()
        await followTimeline()
        #expect(uploadedMonths.last == 2)

        unanswered.withLock { $0 = [] }
        await followTimeline()
        #expect(uploadedMonths.last == 3)
        #expect(asked.withLock { $0.last } == ["150"])
    }

    /// One photo is on the server by its local ID, and one in each of the first two chunks only by its cloud ID.
    private func followStored(whileLookingUp wait: @escaping @Sendable () -> Void = {}) async throws {
        try await store.update([(1, "0"), (2, "another device's 150"), (3, "another device's 600")].map { id, localId in
            StoredAsset(id: id, cloudId: "cloud:\(localId.split(separator: " ").last!)", localId: localId, modifiedAt: nil, files: [.init(type: "photo", sha256: "aa")])
        })
        _ = try await store.add([file], for: "beach", as: .failed)
        statuses.cells = { [beach] in [beach] }
        follow(whileLookingUp: wait, cloudId: { "cloud:\($0)" })
        try await until { self.beach.status == .failed }
    }

    private func followTimeline() async {
        await statuses.followTimeline(of: { photos }) { uploadedMonths.append($0.months.count { $0.uploaded > 0 }) }
    }

    private let file = Upload.File(takenAt: nil, assetId: 7, type: "photo", sha256: "aa", size: 1000, export: "export")

    private func follow(whileLookingUp wait: @escaping @Sendable () -> Void = {}, cloudId: @escaping @Sendable (String) -> String? = { _ in nil }) {
        let lookup = PhotoStatusLookup(store: store) { [weak self] ids in
            self?.asked.withLock { $0.append(ids) }
            wait()
            let unanswered = self?.unanswered.withLock { $0 } ?? []
            return Dictionary(uniqueKeysWithValues: ids.filter { !unanswered.contains($0) }.map { ($0, cloudId($0)) })
        } availableTypes: { _ in [.photo] }
        following = Task { [statuses, progress] in await statuses.follow(lookup, settings: BackupSettings(off: []), progress: progress) }
    }

    private func until(_ condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(5)) }
    }
}
