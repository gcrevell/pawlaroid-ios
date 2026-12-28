import BackgroundTasks
import Synchronization
import Testing
@testable import Pawlaroid

@MainActor @Suite(.timeLimit(.minutes(1)))
struct BackgroundBackupTests {
    private let phone = try! FakePhone()

    @Test("Each task schedules the next one, until the account signs out", arguments: BackgroundBackup.Kind.scheduled)
    func schedulesNext(kind: BackgroundBackup.Kind) async throws {
        let submitted = Mutex<[BackgroundBackup.Kind]>([])
        var cancels = 0
        let model = AppModel(sessionStore: phone.sessionStore, backup: phone.backup { cancels += 1 })
        let background = BackgroundBackup(model: model, canSeePhotos: { true }, isAppActive: { false }) { kind in submitted.withLock { $0.append(kind) } }

        await background.run(kind)

        #expect(submitted.withLock { $0 } == [kind])
        #expect(try #require(kind.request.earliestBeginDate) > .now)
        #expect(phone.steps.first == "settings")
        #expect(cancels == 0)

        model.backup?.signOut()
        #expect(cancels == 1)
        model.phase = .setup
        await background.run(kind)
        await background.schedule()
        #expect(submitted.withLock { $0.count } == 1)
    }

    @Test("Info.plist allows every task")
    func permitted() {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        #expect(permitted == BackgroundBackup.Kind.allCases.map(\.identifier))
    }

    @Test("A tap starts the backup even if iOS turns the task down, which leaves the scheduled ones alone")
    func startedByHand() async throws {
        let submitted = Mutex<[BackgroundBackup.Kind]>([])
        let model = AppModel(sessionStore: phone.sessionStore, backup: phone.backup()), backup = try #require(model.backup)
        let background = BackgroundBackup(model: model, canSeePhotos: { true }, isAppActive: { true }) { kind in
            submitted.withLock { $0.append(kind) }
            throw BGTaskScheduler.Error(.unavailable)
        }

        await background.startByHand()
        try await phone.wait { !backup.isRunning }

        #expect(submitted.withLock { $0 } == [.byHand])
        #expect(phone.steps.contains("settings"))
    }

    @Test("A backup started by hand lasts until its files are uploaded, and shows how many are")
    func byHand() async throws {
        phone.library.photos = [.made("1"), .made("2")]
        let model = AppModel(sessionStore: phone.sessionStore, backup: phone.backup()), backup = try #require(model.backup)
        let background = BackgroundBackup(model: model, canSeePhotos: { true }, isAppActive: { false }) { _ in }
        var shown: [[Int]] = [], isDone: Bool?
        let run = Task { isDone = await background.runByHand(every: .milliseconds(5)) { shown.append([$0[.uploaded], $1, $2]) } }

        try await phone.wait { !backup.isRunning && shown.last == [0, 200, 400] }
        #expect(isDone == nil)
        let uploads = try await phone.store.uploading()
        try await phone.store.markStored(uploads[0])
        try await phone.wait { shown.last == [1, 300, 400] }
        try await phone.store.markStored(uploads[1])
        await run.value

        #expect(isDone == true)
    }

    @Test("Stopping it from the Live Activity ends the backup, even with the app open, and leaves the uploads iOS has")
    func stoppedByHand() async throws {
        phone.library.photos = [.made("sent"), .made("cut off")]
        let model = AppModel(sessionStore: phone.sessionStore, backup: phone.backup()), backup = try #require(model.backup)
        let background = BackgroundBackup(model: model, canSeePhotos: { true }, isAppActive: { true }) { _ in }
        phone.duringExport = { if $0 == "cut off" { while !Task.isCancelled { await Task.yield() } } }
        await background.startByHand()
        let run = Task { await background.runByHand { _, _, _ in } }
        try await phone.wait { phone.steps.contains("export cut off") }

        run.cancel()

        #expect(await run.value == false)
        #expect(!backup.isRunning)
        #expect(try await phone.store.uploading().map(\.localId) == ["sent"])
    }

    @Test("A task that's cut off puts its photo back and leaves the uploads iOS has. If someone started the backup and has the app open, it goes on.", arguments: [
        (isAppActive: false, isByHand: true), (true, false), (true, true),
    ])
    func cutOff(isAppActive: Bool, isByHand: Bool) async throws {
        phone.library.photos = [.made("sent"), .made("cut off")]
        let model = AppModel(sessionStore: phone.sessionStore, backup: phone.backup()), backup = try #require(model.backup)
        let background = BackgroundBackup(model: model, canSeePhotos: { true }, isAppActive: { isAppActive }) { _ in }
        let goesOn = isAppActive && isByHand
        var task: Task<Void, Never>?
        phone.duringExport = { [phone] in
            guard $0 == "cut off" else { return }
            phone.duringExport = { _ in }
            task?.cancel()
            while !Task.isCancelled { await Task.yield() }
        }

        if isByHand { model.startBackup() }
        task = Task { await background.run(.processing) }
        await task?.value
        #expect(backup.isRunning == goesOn)
        try await phone.wait { !backup.isRunning }

        #expect(try await phone.store.uploadStates(localIds: ["sent"]) == ["sent": .uploading])
        #expect(try await phone.store.uploadStates(localIds: ["cut off"]).isEmpty == !goesOn)
        let waiting = goesOn ? 2 : 1
        #expect(try FileManager.default.contentsOfDirectory(atPath: phone.store.exports.path).count == waiting)
        #expect(await backup.uploads.session.allTasks.count == waiting)
    }

    @Test("A refresh queues a few files and ends, unless someone opens the app meanwhile")
    func refresh() async throws {
        phone.library.photos = (1...12).map { .made("\($0)") }
        let session = try #require(try phone.sessionStore.read()), backup = phone.backup()

        await backup.run(for: session, isShort: true)
        #expect(try await phone.store.waitingExports().count == 10)
        #expect(backup.problem == nil)

        phone.duringSettings = {
            phone.duringSettings = {}
            backup.start(for: session)
        }
        await backup.run(for: session, isShort: true)
        #expect(try await phone.store.waitingExports().count == 12)
    }

    @Test("When one of two tasks is cut off, it returns and the other's backup goes on", arguments: [false, true])
    func overlapping(endsRefresh: Bool) async throws {
        phone.library.photos = [.made("1"), .made("2")]
        let session = try #require(try phone.sessionStore.read()), backup = phone.backup()
        let goesOn = Mutex(false)
        phone.duringExport = { _ in while !goesOn.withLock({ $0 }), !Task.isCancelled { await Task.yield() } }
        let refresh = Task { await backup.run(for: session, isShort: true) }
        try await phone.wait { phone.steps.contains("export 1") }
        let processing = Task { await backup.run(for: session, isShort: false) }
        try await Task.sleep(for: .milliseconds(50))

        let (cutOff, other) = endsRefresh ? (refresh, processing) : (processing, refresh)
        cutOff.cancel()
        await cutOff.value
        #expect(backup.isRunning)

        goesOn.withLock { $0 = true }
        await other.value
        #expect(!backup.isRunning)
        #expect(try await phone.store.uploadStates(localIds: ["1", "2"]) == ["1": .uploading, "2": .uploading])
    }
}
