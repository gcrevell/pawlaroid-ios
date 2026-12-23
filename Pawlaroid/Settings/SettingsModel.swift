import Foundation
import Observation

@MainActor @Observable
final class SettingsModel {
    private struct Change {
        let attempt = UUID()
        let value: SettingValue
    }

    private var saved: BackupSettings?
    private var unsaved: [SettingKey: Change] = [:]
    private var isAdmin = false
    private(set) var loadProblem: APIError?
    private(set) var saveProblems: [SettingKey: APIError] = [:]
    private(set) var isReachable = true

    private let api: any SettingsAPI
    private var answerCount = 0
    private var lastSave: Task<Void, Never>?

    init(api: any SettingsAPI) {
        self.api = api
    }

    var settings: BackupSettings? {
        guard var settings = saved else { return nil }
        for (key, change) in unsaved { settings.set(key, to: change.value) }
        return settings
    }

    var sections: [BackupSettings.Section] {
        settings?.sections.filter { isAdmin || !$0.adminOnly } ?? []
    }

    func load() async {
        loadProblem = nil
        let answersBefore = answerCount
        do {
            async let user = api.me()
            async let settings = api.settings()
            let answer = try await (user: user, settings: settings)
            guard answerCount == answersBefore else { return }
            isAdmin = answer.user.isAdmin
            accept(answer.settings)
        } catch {
            guard answerCount == answersBefore else { return }
            loadProblem = problem(error)
        }
    }

    /// Saves go one at a time, so the server gets them in order and no answer is older than the one before it.
    @discardableResult
    func change(_ key: SettingKey, to value: SettingValue) -> Task<Void, Never> {
        let change = Change(value: value)
        unsaved[key] = change
        saveProblems[key] = nil
        let save = Task { [lastSave] in
            await lastSave?.value
            await send(change, for: key)
        }
        lastSave = save
        return save
    }

    func forgetSaveProblems() {
        saveProblems = [:]
    }

    private func send(_ change: Change, for key: SettingKey) async {
        var isLatest: Bool { unsaved[key]?.attempt == change.attempt }
        guard isLatest else { return }
        defer { if isLatest { unsaved[key] = nil } }
        do {
            accept(try await api.save(change.value, for: key))
        } catch {
            let problem = problem(error)
            if problem == .unreachable {
                for key in unsaved.keys { saveProblems[key] = problem }
                unsaved = [:]
            } else if isLatest {
                saveProblems[key] = problem
            }
        }
    }

    private func accept(_ settings: BackupSettings) {
        saved = settings
        answerCount += 1
        isReachable = true
        loadProblem = nil
    }

    private func problem(_ error: any Error) -> APIError? {
        guard let error = error as? APIError else { return nil }
        isReachable = error != .unreachable && error != .notPawlaroid
        return error
    }
}
