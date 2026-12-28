import Foundation
import Testing
@testable import Pawlaroid

@MainActor @Suite(.timeLimit(.minutes(1)))
struct SignOutTests {
    enum WayOut: CaseIterable {
        case signOut, sessionEnded, otherServer
    }

    private let phone = try! FakePhone()

    @Test("Each way out leaves no uploads, rows or files, and signing in again starts with a full sync", arguments: WayOut.allCases)
    func signedOut(way: WayOut) async throws {
        let backup = phone.backup(), upload = try await startUploading(backup)
        let api = StubServer(status: way == .sessionEnded ? 401 : 204)
        let model = AppModel(sessionStore: phone.sessionStore, backup: backup, makeClient: { _, token in api.client(token: token) })

        switch way {
        case .signOut: await model.signOut()
        case .sessionEnded: await model.checkSession()
        case .otherServer:
            await model.open(try #require(URL(string: "pawlaroid://pair?server=http%3A%2F%2F192.168.1.99%3A7875&code=ABCD-EFGH-JKMN")))
            await model.replaceServer(try #require(model.replacingLink))
        }

        #expect(model.phase == .setup)
        try await phone.wait { try await phone.store.lastFullSync() == nil }
        #expect(try rows() == 0)
        #expect(!FileManager.default.fileExists(atPath: phone.store.exports.path))
        try await phone.wait { await backup.uploads.session.allTasks.isEmpty }

        for status in [201, 422, 500, nil] {
            _ = try await UploadAnswers(store: phone.store, exporter: phone).handle(FinishedUpload(upload: upload, status: status, body: Data()))
        }
        #expect(try rows() == 0)

        backup.start(for: try #require(try phone.sessionStore.read()))
        try await phone.wait { !backup.isRunning }
        #expect(phone.steps.count { $0 == "all assets" } == 2)
    }

    @Test("Opening the app with no session deletes what signing out didn't get to, and a session that can't be read deletes nothing")
    func closedWhileSigningOut() async throws {
        let backup = phone.backup()
        _ = try await startUploading(backup)

        phone.sessionStore.failures.withLock { $0 = 1 }
        _ = AppModel(sessionStore: phone.sessionStore, backup: backup)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await phone.store.lastFullSync() != nil)

        phone.sessionStore.session.withLock { $0 = nil }
        _ = AppModel(sessionStore: phone.sessionStore, backup: backup)
        try await phone.wait { try await phone.store.lastFullSync() == nil }
        #expect(try rows() == 0)
    }

    /// Leaves a row in every table.
    private func startUploading(_ backup: Backup) async throws -> Upload {
        phone.library.photos = [.made("1")]
        backup.start(for: try #require(try phone.sessionStore.read()))
        try await phone.wait { !backup.isRunning && phone.server.requests.count == 1 }
        let upload = try #require(try await phone.store.uploading().first)
        _ = try await phone.store.refuse(upload)
        try await phone.store.move(upload.id, to: .uploading)
        try await phone.store.startDescribing("2")
        return upload
    }

    private func rows() throws -> Int {
        let database = try SQLiteDatabase(file: phone.folder.appending(path: "backup.sqlite"))
        let tables = try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite%' AND name <> 'full_sync'") {
            $0.text(0) ?? ""
        }
        return try tables.map { table in try database.query("SELECT COUNT(*) FROM \(table)") { $0.int(0) }[0] }.reduce(0, +)
    }
}
