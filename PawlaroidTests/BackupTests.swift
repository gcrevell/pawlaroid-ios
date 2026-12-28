import Foundation
import Testing
@testable import Pawlaroid

@MainActor @Suite(.timeLimit(.minutes(1)))
struct BackupTests {
    private let session = SavedSession(origin: "http://192.168.1.20:7875", token: "new", username: "alex", deviceId: 1, deviceName: "iPhone")

    @Test("Starting twice runs one backup, and starting after it's done runs another")
    func startedTwice() async throws {
        let phone = try FakePhone(), backup = phone.backup()
        phone.duringSettings = { [session] in backup.start(for: session) }

        backup.start(for: session)
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(phone.steps.count { $0 == "settings" } == 1)

        phone.duringSettings = {}
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(phone.steps.count { $0 == "settings" } == 2)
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

    @Test("Without the server or a session it stops and says so", arguments: [
        (APIError.unreachable, Backup.Problem.notReachable), (.unauthorized(nil), .signedOut),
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

private extension FakePhone {
    @MainActor func backup() -> Backup {
        Backup(store: store, library: library, exporter: self, makeAPI: { _ in self }) { [store, sessionStore, server] in
            UploadSession(store: store, sessionStore: sessionStore, configuration: server.configuration, finished: $0)
        }
    }
}
