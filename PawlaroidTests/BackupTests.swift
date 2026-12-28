import Foundation
import Testing
@testable import Pawlaroid

@MainActor @Suite(.timeLimit(.minutes(1)))
struct BackupTests {
    private let session = SavedSession(origin: "http://192.168.1.20:7875", token: "new", username: "alex", deviceId: 1, deviceName: "iPhone")

    @Test("Starting twice runs one backup, and starting after it's done runs another")
    func startedTwice() async throws {
        let phone = try FakePhone(), backup = phone.backup()

        backup.start(for: session)
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(phone.steps.count { $0 == "settings" } == 1)

        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(phone.steps.count { $0 == "settings" } == 2)
    }

    @Test("Starting during a backup finds the photos taken since it began")
    func startedDuring() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("old")]
        phone.duringExport = { [session] in
            guard $0 == "old" else { return }
            phone.library.photos = [.made("new"), .made("old")]
            backup.start(for: session)
        }

        backup.start(for: session)
        try await phone.wait { !backup.isRunning }

        #expect(phone.steps.filter { $0.hasPrefix("export") } == ["export old", "export new"])
        #expect(phone.steps.count { $0 == "settings" } == 2)
    }

    @Test("A backup that is canceled can't resume the uploads after a stop")
    func canceledResume() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        _ = try await phone.store.add([.init(takenAt: nil, assetId: 7, type: "photo", sha256: "aa", size: 0, export: "waiting")], for: "a")
        try FileManager.default.createDirectory(at: phone.store.exports, withIntermediateDirectories: true)
        try Data().write(to: phone.store.exports.appending(path: "waiting"))
        try await backup.uploads.stop()

        let resume = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await backup.uploads.resume()
        }

        await #expect(throws: CancellationError.self) { try await resume.value }
        try await backup.uploads.start()
        #expect(try await phone.store.uploading() == [])
    }

    @Test("Signing out stops it, and takes the files back from iOS")
    func signedOut() async throws {
        let phone = try FakePhone(), backup = phone.backup(), api = StubServer(status: 204)
        phone.library.photos = [.made("1")]
        let model = AppModel(sessionStore: phone.sessionStore, backup: backup, makeClient: { _, token in api.client(token: token) })
        model.startBackup()
        try await phone.wait { !backup.isRunning && phone.server.requests.count == 1 }
        phone.duringSettings = { try await Task.sleep(for: .seconds(60)) }
        model.startBackup()
        try await phone.wait { phone.steps.last == "settings" }

        await model.signOut()

        #expect(!backup.isRunning)
        try await phone.wait { try await phone.store.uploading().isEmpty }
        model.startBackup()
        #expect(!backup.isRunning)
    }

    @Test("A full server stops the uploads, and the next start tries again")
    func outOfSpace() async throws {
        let phone = try FakePhone(server: StubServer(status: 507)), backup = phone.backup()
        phone.library.photos = [.made("1")]

        for count in 1...2 {
            backup.start(for: session)
            #expect(backup.problem == nil)
            try await phone.wait { backup.problem == .outOfSpace }
            #expect(!backup.isRunning)
            #expect(phone.server.requests.count == count)
            try await phone.wait { try await phone.store.nextUploads(limit: 1).count == 1 }
        }
    }

    @Test("A backup that can't go on says why, until the next start", arguments: [
        (APIError.unreachable, Backup.Problem.notReachable), (.unauthorized(nil), .signedOut), (.server(nil, status: 500), .other),
    ])
    func problems(failure: APIError, problem: Backup.Problem) async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.settingsFailure = failure

        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(backup.problem == problem)

        phone.settingsFailure = nil
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(backup.problem == nil)
    }

    @Test("An upload the server refuses for its session says it's signed out")
    func refusedSession() async throws {
        let phone = try FakePhone(server: StubServer(status: 401)), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { backup.problem == .signedOut }
    }

    @Test("A backup that lost the server while the app was away runs again when the app comes back")
    func lostWhileAway() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.settingsFailure = .unreachable
        phone.duringSettings = { [session] in
            guard phone.steps.count == 1 else { return phone.settingsFailure = nil }
            backup.start(for: session)
        }

        backup.start(for: session)
        try await phone.wait { !backup.isRunning }

        #expect(phone.steps.prefix(2) == ["settings", "settings"])
        #expect(backup.problem == nil)
    }

    @Test("An upload that gets no answer, or a proxy's, says the server can't be reached", arguments: [
        StubServer(failing: .cannotConnectToHost), StubServer(status: 502), StubServer(status: 404, body: "Not Found"), StubServer(status: 200, body: "<html>"),
    ])
    func unansweredUpload(server: StubServer) async throws {
        let phone = try FakePhone(server: server), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { !backup.isRunning && backup.problem == .notReachable }
    }

    @Test("Once an upload gets through again, the backup goes on")
    func reachableAgain() async throws {
        let phone = try FakePhone(server: StubServer(status: 200)), backup = phone.backup()
        phone.settingsFailure = .unreachable
        backup.start(for: session)
        try await phone.wait { backup.problem == .notReachable && !backup.isRunning }

        phone.settingsFailure = nil
        _ = try await phone.store.add([.init(takenAt: nil, assetId: 7, type: "photo", sha256: "aa", size: 0, export: "waiting")], for: "a")
        try FileManager.default.createDirectory(at: phone.store.exports, withIntermediateDirectories: true)
        try Data().write(to: phone.store.exports.appending(path: "waiting"))
        try await backup.uploads.start()
        try await phone.wait { phone.steps.count { $0 == "settings" } == 2 && !backup.isRunning }
        #expect(backup.problem == nil)
    }

    @Test("A server that goes away while files upload is noticed, and once it's back, iOS gets the file again and the backup goes on")
    func watched() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { !backup.isRunning && phone.server.requests.count == 1 }
        #expect(backup.problem == nil)

        let watch = Task { await backup.watchServer(every: .milliseconds(5)) }
        defer { watch.cancel() }
        phone.settingsFailure = .unreachable
        try await phone.wait { backup.problem == .notReachable }

        phone.library.photos = [.made("2"), .made("1")]
        phone.settingsFailure = nil
        try await phone.wait { phone.steps.contains("export 2") && !backup.isRunning }
        #expect(backup.problem == nil)
        try await phone.wait { phone.server.requests.count { $0.url == phone.server.requests[0].url } == 2 }
    }

    @Test("A scheduled backup that lost the server doesn't start again when the app is opened")
    func scheduledLost() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("1")]
        phone.settingsFailure = .unreachable
        await backup.run(for: session, isShort: true)
        #expect(backup.problem == .notReachable)

        phone.settingsFailure = nil
        let watch = Task { await backup.watchServer(every: .milliseconds(5)) }
        defer { watch.cancel() }
        try await phone.wait { backup.problem == nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!backup.isRunning)
        #expect(!phone.steps.contains("export 1"))
    }

    @Test("A server that was lost is remembered after the app is left and opened again")
    func watchedAgain() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { !backup.isRunning && phone.server.requests.count == 1 }

        phone.settingsFailure = .unreachable
        let watch = Task { await backup.watchServer(every: .milliseconds(5)) }
        try await phone.wait { backup.problem == .notReachable }
        watch.cancel()
        await watch.value

        phone.settingsFailure = nil
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(phone.server.requests.count == 1)
        let nextWatch = Task { await backup.watchServer(every: .milliseconds(5)) }
        defer { nextWatch.cancel() }
        try await phone.wait { phone.server.requests.count == 2 }
    }

    @Test("A file waiting for its next try is sent once the server is back")
    func waitEnded() async throws {
        let phone = try FakePhone(server: StubServer(status: 502)), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { try await phone.store.nextTryAt() != nil && !backup.isRunning }

        phone.settingsFailure = .unreachable
        let watch = Task { await backup.watchServer(every: .milliseconds(5)) }
        defer { watch.cancel() }
        let asked = phone.steps.count { $0 == "settings" }
        try await phone.wait { phone.steps.count { $0 == "settings" } > asked + 1 }
        #expect(phone.server.requests.count == 1)

        phone.settingsFailure = nil
        try await phone.wait { phone.server.requests.count == 2 }
    }

    @Test("A backup that fails while the server answers is tried again only once")
    func triedAgainOnce() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("1")]
        phone.failures["1"] = APIError.unreachable
        backup.start(for: session)
        try await phone.wait { backup.problem == .notReachable && !backup.isRunning }

        let watch = Task { await backup.watchServer(every: .milliseconds(1)) }
        defer { watch.cancel() }
        try await phone.wait { phone.steps.count { $0 == "describe 1" } == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.steps.count { $0 == "describe 1" } == 2)
        #expect(backup.problem == .notReachable)
    }

    @Test("After a retry that worked, the next failure gets one too")
    func triedAgainLater() async throws {
        let phone = try FakePhone(server: StubServer(status: 502)), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { try await phone.store.nextTryAt() != nil && !backup.isRunning }
        #expect(backup.problem == .notReachable)

        let watch = Task { await backup.watchServer(every: .milliseconds(5)) }
        defer { watch.cancel() }
        try await phone.wait { backup.problem == nil && !backup.isRunning }

        try await backup.uploads.endWaits()
        try await phone.wait { try await phone.store.nextTryAt() != nil && phone.server.requests.count == 2 }
        try await phone.wait { backup.problem == nil }
    }

    @Test("The time the app was away doesn't count against an upload that waits for its answer")
    func away() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.library.photos = [.made("1")]
        backup.start(for: session)
        try await phone.wait { !backup.isRunning && phone.server.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(200))

        let start = ContinuousClock.now
        let watch = Task { await backup.watchServer(every: .milliseconds(5), patience: .milliseconds(200)) }
        defer { watch.cancel() }
        try await phone.wait { phone.server.requests.count == 2 }
        #expect(.now - start >= .milliseconds(200))
    }

    @Test("With nothing to upload, the server is left alone")
    func nothingToWatch() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }

        let watch = Task { await backup.watchServer(every: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(100))
        watch.cancel()
        #expect(phone.steps.count { $0 == "settings" } == 1)
    }

    @Test("A photo the server didn't expect is prepared again once")
    func preparedAgain() async throws {
        let phone = try FakePhone(server: StubServer(status: 422)), backup = phone.backup()
        phone.library.photos = [.made("1")]

        backup.start(for: session)
        try await phone.wait { phone.server.requests.count == 2 }
        try await phone.wait { try await phone.store.uploadStates(localIds: ["1"]) == ["1": .failed] && !backup.isRunning }

        #expect(phone.steps.count { $0 == "describe 1" } == 2)
    }
}

extension FakePhone {
    @MainActor func backup(cancelBackgroundTasks: @escaping () -> Void = {}) -> Backup {
        Backup(store: store, library: library, exporter: self, makeAPI: { _ in self }, cancelBackgroundTasks: cancelBackgroundTasks) { [store, sessionStore, server] in
            UploadSession(store: store, sessionStore: sessionStore, configuration: server.configuration, finished: $0)
        }
    }
}
