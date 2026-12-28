import SwiftUI
import Testing
@testable import Pawlaroid

@MainActor
private final class FakeSettingsAPI: SettingsAPI {
    struct Save: Equatable {
        let key: SettingKey
        let value: SettingValue
    }

    var isAdmin = true
    var stored = example
    var loadFailure: APIError?
    var holdsLoads = false
    private(set) var saves: [Save] = []
    private var heldSaves: [CheckedContinuation<BackupSettings, any Error>] = []
    private var heldLoads: [CheckedContinuation<Void, Never>] = []

    func me() async throws -> User {
        User(id: 1, username: "alex", isAdmin: isAdmin, createdAt: "2026-11-02T09:14:00.000Z")
    }

    func settings() async throws -> BackupSettings {
        let answer = stored
        if holdsLoads { await withCheckedContinuation { heldLoads.append($0) } }
        if let loadFailure { throw loadFailure }
        return answer
    }

    func save(_ value: SettingValue, for key: SettingKey) async throws -> BackupSettings {
        saves.append(Save(key: key, value: value))
        return try await withCheckedThrowingContinuation { heldSaves.append($0) }
    }

    func waitForLoad() async {
        while heldLoads.isEmpty { await Task.yield() }
    }

    func answerLoad() {
        heldLoads.removeFirst().resume()
    }

    func answerSave(failing failure: APIError? = nil) async {
        while heldSaves.isEmpty { await Task.yield() }
        let answer = heldSaves.removeFirst()
        if let failure { return answer.resume(throwing: failure) }
        let save = saves[saves.count - heldSaves.count - 1]
        stored.set(save.key, to: save.value)
        answer.resume(returning: stored)
    }
}

private func setting(_ key: SettingKey, _ type: Setting.Kind, _ value: SettingValue, options: [Setting.Option]? = nil, off: Setting.DisabledWhen? = nil) -> Setting {
    Setting(
        key: key, type: type, name: key.rawValue, description: nil, info: nil, disabledWhen: off,
        min: nil, max: nil, step: nil, unit: nil, options: options, value: value)
}

private let example = BackupSettings(sections: [
    .init(id: "files", name: "Files", icon: "folder", description: "", adminOnly: true, settings: [
        setting(.photoPath, .photoPath, .text("{FILENAME}")),
    ]),
    .init(id: "uploads", name: "Uploads", icon: "upload", description: "", adminOnly: false, settings: [
        setting(.videos, .boolean, .bool(true)),
        setting(.screenRecordings, .boolean, .bool(true), off: .init(key: "videos", is: .bool(false), message: "Skipped while Videos is off.")),
        setting(.screenshots, .boolean, .bool(true)),
        setting(.edits, .dropdown, .text("both"), options: [
            .init(value: "both", name: "Original and edit", description: "", warning: nil),
            .init(value: "edit", name: "Just the edit", description: "", warning: "The original is deleted."),
        ]),
    ]),
    .init(id: "sync", name: "Sync", icon: "refresh", description: "", adminOnly: false, settings: [
        setting(.fullSyncDays, .number, .number(7)),
    ]),
])

private let refusal = APIError.rejected("Nothing was saved. Check Videos.", status: 400, code: "invalid_setting")

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SettingsModelTests {
    private let api = FakeSettingsAPI()
    private let model: SettingsModel

    init() {
        model = SettingsModel(api: api)
    }

    @Test("A change shows before the answer, sends one setting, and takes every value from the answer")
    func changeShowsAtOnce() async {
        await model.load()
        let save = model.change(.videos, to: .bool(false))
        #expect(model.settings?.videos == false)
        api.stored.set(.fullSyncDays, to: .number(30))
        await api.answerSave()
        await save.value
        #expect(api.saves == [.init(key: .videos, value: .bool(false))])
        #expect(model.settings == api.stored)
        #expect(model.settings?.fullSyncDays == 30)
        #expect(model.saveProblems.isEmpty)
    }

    @Test("A refusal and a lost connection each put the old value back and keep the reason until the next change", arguments: [
        (refusal, true), (.server(nil, status: 500), true), (.unreachable, false), (.notPawlaroid, false), (.server(nil, status: 502), false),
    ])
    func failedSave(failure: APIError, isReachable: Bool) async {
        await model.load()
        let save = model.change(.videos, to: .bool(false))
        await api.answerSave(failing: failure)
        await save.value
        #expect(model.settings == example)
        #expect(model.saveProblems == [.videos: failure])
        #expect(model.isReachable == isReachable)
        let retry = model.change(.videos, to: .bool(false))
        #expect(model.saveProblems.isEmpty)
        await api.answerSave()
        await retry.value
        #expect(model.settings?.videos == false)
        #expect(model.isReachable)
    }

    @Test("Turning Videos off locks Screen recordings before it's saved, and its own value comes back with Videos", arguments: [true, false])
    func offBecauseOfAnother(value: Bool) async throws {
        api.stored.set(.screenRecordings, to: .bool(value))
        await model.load()
        var recordings: Setting { get throws { try #require(model.sections.flatMap(\.settings).first { $0.key == .screenRecordings }) } }
        #expect(try !model.isLocked(recordings))
        let off = model.change(.videos, to: .bool(false))
        #expect(try model.reasonOff(for: recordings) == "Skipped while Videos is off.")
        #expect(try model.isLocked(recordings))
        await api.answerSave()
        await off.value
        #expect(try model.isLocked(recordings))
        let on = model.change(.videos, to: .bool(true))
        #expect(try model.reasonOff(for: recordings) == nil)
        await api.answerSave(failing: refusal)
        await on.value
        #expect(try model.isLocked(recordings))
        let retry = model.change(.videos, to: .bool(true))
        await api.answerSave()
        await retry.value
        #expect(try !model.isLocked(recordings))
        #expect(try recordings.value == .bool(value))
    }

    @Test("Losing the server locks every setting without a reason of its own, and a later answer unlocks them", arguments: [
        (APIError.unreachable, true), (.notPawlaroid, true), (.server(nil, status: 502), true), (refusal, false),
    ])
    func lostServer(failure: APIError, locks: Bool) async {
        await model.load()
        var settings: [Setting] { model.sections.flatMap(\.settings) }
        api.loadFailure = failure
        await model.load()
        #expect(settings.map(model.isLocked) == settings.map { _ in locks })
        #expect(settings.allSatisfy { model.reasonOff(for: $0) == nil })
        #expect(model.settings == example)
        api.loadFailure = nil
        await model.load()
        #expect(!settings.contains(where: model.isLocked))
        let save = model.change(.videos, to: .bool(false))
        await api.answerSave(failing: failure)
        await save.value
        #expect(settings.map(model.isLocked) == settings.map { _ in locks })
    }

    @Test("A change still in its pause when a load loses the server is undone with its reason, and a later answer unlocks it")
    func lostServerDuringPause() async {
        let model = SettingsModel(api: api, pause: .milliseconds(20))
        await model.load()
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        api.loadFailure = .unreachable
        await model.load()
        await api.answerSave(failing: .unreachable)
        while model.saveProblems.isEmpty { await Task.yield() }
        #expect(model.settings == example)
        #expect(model.saveProblems == [.fullSyncDays: .unreachable])
        #expect(!model.isReachable)
        api.loadFailure = nil
        await model.load()
        #expect(model.isReachable)
    }

    @Test("Picking a choice shows the server's warning for it, and a failed save goes back to the old choice", arguments: [nil, refusal])
    func pickedChoice(failure: APIError?) async {
        var picked: Setting.Option? { model.sections.flatMap(\.settings).first { $0.key == .edits }?.pickedOption }
        await model.load()
        #expect(picked?.value == "both")
        #expect(picked?.warning == nil)
        let save = model.change(.edits, to: .text("edit"))
        #expect(picked?.warning == "The original is deleted.")
        await api.answerSave(failing: failure)
        await save.value
        #expect(picked?.value == (failure == nil ? "edit" : "both"))
    }

    @Test("Quick changes to one setting wait for the first answer, then send only the last", arguments: [nil, refusal])
    func quickChanges(firstFailure: APIError?) async throws {
        await model.load()
        let first = model.change(.fullSyncDays, to: .number(8))
        while api.saves.isEmpty { await Task.yield() }
        model.change(.fullSyncDays, to: .number(9))
        let last = model.change(.fullSyncDays, to: .number(10))
        await api.answerSave(failing: firstFailure)
        await first.value
        #expect(model.settings?.fullSyncDays == 10)
        for _ in 0..<100 { await Task.yield() }
        try #require(api.saves.map(\.value) == [.number(8), .number(10)])
        await api.answerSave()
        await last.value
        #expect(model.settings?.fullSyncDays == 10)
        #expect(model.saveProblems.isEmpty)
    }

    @Test("When the last of two quick changes fails, the value the first one saved comes back")
    func lastOfTwoFails() async {
        await model.load()
        model.change(.fullSyncDays, to: .number(8))
        while api.saves.isEmpty { await Task.yield() }
        let last = model.change(.fullSyncDays, to: .number(9))
        await api.answerSave()
        await api.answerSave(failing: refusal)
        await last.value
        #expect(model.settings?.fullSyncDays == 8)
        #expect(model.saveProblems == [.fullSyncDays: refusal])
    }

    @Test("Changes to two settings go one at a time, and each keeps its own value and result", arguments: [nil, refusal])
    func twoSettings(firstFailure: APIError?) async {
        await model.load()
        let first = model.change(.videos, to: .bool(false))
        let second = model.change(.screenshots, to: .bool(false))
        for _ in 0..<100 { await Task.yield() }
        #expect(api.saves.map(\.key) == [.videos])
        await api.answerSave(failing: firstFailure)
        await first.value
        #expect(model.settings?.videos == (firstFailure != nil))
        #expect(model.settings?.screenshots == false)
        await api.answerSave()
        await second.value
        #expect(api.saves.map(\.key) == [.videos, .screenshots])
        #expect(model.settings == api.stored)
        #expect(model.saveProblems[.videos] == firstFailure)
        #expect(model.saveProblems[.screenshots] == nil)
    }

    @Test("A lost connection undoes every change still waiting, and a change made right after it is sent")
    func lostConnectionUndoesWaitingChanges() async throws {
        await model.load()
        let first = model.change(.videos, to: .bool(false))
        while api.saves.isEmpty { await Task.yield() }
        model.change(.videos, to: .bool(true))
        model.change(.screenshots, to: .bool(false))
        model.change(.fullSyncDays, to: .number(9))
        await api.answerSave(failing: .unreachable)
        await first.value
        try #require(model.settings == example)
        #expect(model.saveProblems == [.videos: .unreachable, .screenshots: .unreachable, .fullSyncDays: .unreachable])
        for _ in 0..<100 { await Task.yield() }
        try #require(api.saves.count == 1)
        let retry = model.change(.screenshots, to: .bool(false))
        #expect(model.settings?.screenshots == false)
        await api.answerSave()
        await retry.value
        #expect(api.saves == [.init(key: .videos, value: .bool(false)), .init(key: .screenshots, value: .bool(false))])
        #expect(model.settings == api.stored)
        #expect(model.saveProblems == [.videos: .unreachable, .fullSyncDays: .unreachable])
    }

    @Test("Quick steps show at once and send only the last after the pause, without holding up another setting")
    func pausedChanges() async throws {
        let model = SettingsModel(api: api, pause: .milliseconds(200))
        await model.load()
        for days in 8...17 {
            model.changeAfterPause(.fullSyncDays, to: .number(days))
            #expect(model.settings?.fullSyncDays == days)
        }
        let other = model.change(.videos, to: .bool(false))
        await api.answerSave()
        await other.value
        #expect(model.settings?.fullSyncDays == 17)
        await api.answerSave(failing: refusal)
        while model.saveProblems.isEmpty { await Task.yield() }
        #expect(api.saves == [.init(key: .videos, value: .bool(false)), .init(key: .fullSyncDays, value: .number(17))])
        #expect(model.settings?.fullSyncDays == 7)
        #expect(model.saveProblems == [.fullSyncDays: refusal])
    }

    @Test("A number typed during the pause replaces the one waiting")
    func typedDuringPause() async throws {
        let model = SettingsModel(api: api, pause: .milliseconds(20))
        await model.load()
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        let typed = model.change(.fullSyncDays, to: .number(30))
        await api.answerSave()
        await typed.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(api.saves.map(\.value) == [.number(30)])
        #expect(model.settings?.fullSyncDays == 30)
    }

    @Test("Going to the background saves a waiting change at once, and only once")
    func endsPauses() async throws {
        let model = SettingsModel(api: api, pause: .milliseconds(200))
        await model.load()
        #expect(model.endPauses() == nil)
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        let save = try #require(model.endPauses())
        try await Task.sleep(for: .milliseconds(300))
        await api.answerSave()
        await save.value
        #expect(model.settings == api.stored)
        for _ in 0..<100 { await Task.yield() }
        #expect(api.saves.map(\.value) == [.number(8)])
    }

    @Test("A connection lost during the pause undoes the waiting change, and it isn't sent later")
    func lostConnectionDuringPause() async throws {
        let model = SettingsModel(api: api, pause: .milliseconds(100))
        await model.load()
        let save = model.change(.videos, to: .bool(false))
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        await api.answerSave(failing: .unreachable)
        await save.value
        #expect(model.settings == example)
        #expect(model.saveProblems == [.videos: .unreachable, .fullSyncDays: .unreachable])
        try await Task.sleep(for: .milliseconds(200))
        #expect(api.saves.count == 1)
    }

    @Test("Leaving the page forgets the failures so far, but not one from a save that's still waiting")
    func forgetsSaveProblems() async {
        await model.load()
        let failed = model.change(.videos, to: .bool(false))
        await api.answerSave(failing: refusal)
        await failed.value
        let waiting = model.change(.screenshots, to: .bool(false))
        model.forgetSaveProblems()
        #expect(model.saveProblems.isEmpty)
        #expect(model.settings?.screenshots == false)
        await api.answerSave(failing: refusal)
        await waiting.value
        #expect(model.saveProblems == [.screenshots: refusal])
    }

    private func window(showing host: UIViewController) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = host
        window.isHidden = false
        return window
    }

    /// SwiftUI only makes accessibility elements while the simulator has accessibility on, and a new simulator has it off.
    /// No public API turns it on. Returns whether it was on before.
    private func setAccessibility(_ isOn: Bool) throws -> Bool {
        let library = try #require(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let isEnabled = try #require(dlsym(library, "_AXSApplicationAccessibilityEnabled"))
        let setEnabled = try #require(dlsym(library, "_AXSApplicationAccessibilitySetEnabled"))
        let wasOn = unsafeBitCast(isEnabled, to: (@convention(c) () -> DarwinBoolean).self)().boolValue
        unsafeBitCast(setEnabled, to: (@convention(c) (DarwinBoolean) -> Void).self)(DarwinBoolean(isOn))
        return wasOn
    }

    @Test("Without the server, VoiceOver says every control is dimmed, and why")
    func lockedControls() async throws {
        let wasOn = try setAccessibility(true)
        defer { _ = try? setAccessibility(wasOn) }
        func buttons(in object: NSObject) -> [NSObject] {
            let isButton = object.isAccessibilityElement && !object.accessibilityTraits.isDisjoint(with: [.button, .toggleButton])
            let elements = object.accessibilityElements ?? (object as? UIView)?.subviews ?? []
            return (isButton ? [object] : []) + elements.compactMap { $0 as? NSObject }.flatMap(buttons)
        }
        await model.load()
        let window = try window(showing: UIHostingController(rootView: BackupSettingsView().environment(model).environment(\.scenePhase, .inactive)))
        defer { window.isHidden = true }
        while buttons(in: window).count < 9 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!buttons(in: window).contains { $0.accessibilityTraits.contains(.notEnabled) })
        api.loadFailure = .unreachable
        await model.load()
        try await Task.sleep(for: .milliseconds(500))
        let locked = buttons(in: window)
        #expect(locked.count == 9)
        #expect(locked.allSatisfy { $0.accessibilityTraits.contains(.notEnabled) && $0.accessibilityHint == "Can't reach your server" })
    }

    @Test("Taking a failure leaves the others, and it's gone from the page")
    func takesSaveProblem() async {
        await model.load()
        let path = model.change(.photoPath, to: .text("a//b"))
        await api.answerSave(failing: refusal)
        await path.value
        let videos = model.change(.videos, to: .bool(false))
        await api.answerSave(failing: refusal)
        await videos.value
        #expect(model.takeSaveProblem(for: .photoPath) == refusal)
        #expect(model.takeSaveProblem(for: .photoPath) == nil)
        #expect(model.saveProblems == [.videos: refusal])
    }

    @Test("Popping the Backup settings page forgets its failures, and still saves a waiting change")
    func poppingThePage() async throws {
        func root(_ path: [Int]) -> some View {
            NavigationStack(path: .constant(path)) {
                Color.clear.navigationDestination(for: Int.self) { _ in BackupSettingsView() }
            }
            .environment(model).environment(\.scenePhase, .active)
        }
        let host = UIHostingController(rootView: root([1]))
        let window = try window(showing: host)
        defer { window.isHidden = true }
        while model.settings == nil { try await Task.sleep(for: .milliseconds(10)) }
        let save = model.change(.videos, to: .bool(false))
        await api.answerSave(failing: refusal)
        await save.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.saveProblems == [.videos: refusal])
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        host.rootView = root([])
        while !model.saveProblems.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await api.answerSave()
        #expect(api.saves.last == .init(key: .fullSyncDays, value: .number(8)))
    }

    @Test("A load that a save overtook doesn't bring back the older values or a problem", arguments: [nil, APIError.unreachable])
    func overtakenLoad(failure: APIError?) async {
        await model.load()
        api.holdsLoads = true
        let load = Task { await model.load() }
        await api.waitForLoad()
        let save = model.change(.videos, to: .bool(false))
        await api.answerSave()
        await save.value
        api.loadFailure = failure
        api.answerLoad()
        await load.value
        #expect(model.settings?.videos == false)
        #expect(model.loadProblem == nil)
        #expect(model.isReachable)
    }

    @Test("A load during a change's pause doesn't undo it, and it's still sent")
    func loadDuringPause() async {
        let model = SettingsModel(api: api, pause: .milliseconds(100))
        await model.load()
        model.changeAfterPause(.fullSyncDays, to: .number(8))
        await model.load()
        #expect(model.settings?.fullSyncDays == 8)
        await api.answerSave()
        #expect(api.saves == [.init(key: .fullSyncDays, value: .number(8))])
    }

    @Test("A load while a change is being saved doesn't undo it, and one after a failed save keeps the reason")
    func loadDuringSave() async {
        await model.load()
        let save = model.change(.videos, to: .bool(false))
        while api.saves.isEmpty { await Task.yield() }
        api.stored.set(.fullSyncDays, to: .number(30))
        await model.load()
        #expect(model.settings?.fullSyncDays == 30)
        #expect(model.settings?.videos == false)
        await api.answerSave(failing: refusal)
        await save.value
        await model.load()
        #expect(model.settings?.videos == true)
        #expect(model.saveProblems == [.videos: refusal])
    }

    @Test("An admin sees Files, and someone else doesn't but still has its values", arguments: [true, false])
    func filesIsForAdmins(isAdmin: Bool) async {
        api.isAdmin = isAdmin
        await model.load()
        #expect(model.sections.map(\.id) == (isAdmin ? ["files", "uploads", "sync"] : ["uploads", "sync"]))
        #expect(model.settings == example)
    }

    @Test("A failed load keeps the last values, and its reason until the server answers")
    func failedLoad() async {
        api.loadFailure = .unreachable
        await model.load()
        #expect(model.settings == nil)
        #expect(model.loadProblem == .unreachable)
        #expect(!model.isReachable)
        api.loadFailure = nil
        await model.load()
        #expect(model.settings == example)
        #expect(model.loadProblem == nil)
        #expect(model.isReachable)
        api.loadFailure = .unreachable
        await model.load()
        #expect(model.settings == example)
        #expect(model.loadProblem == .unreachable)
        #expect(!model.isReachable)
        let save = model.change(.videos, to: .bool(false))
        await api.answerSave()
        await save.value
        #expect(model.loadProblem == nil)
        #expect(model.isReachable)
    }
}
