import Foundation

protocol SettingsAPI: Sendable {
    func me() async throws -> User
    func settings() async throws -> BackupSettings
    func save(_ value: SettingValue, for key: SettingKey) async throws -> BackupSettings
}

extension APIClient: SettingsAPI {
    func settings() async throws -> BackupSettings {
        try await send("api/v1/settings")
    }

    func save(_ value: SettingValue, for key: SettingKey) async throws -> BackupSettings {
        struct Change: Encodable { let key: SettingKey, value: SettingValue }
        struct Body: Encodable { let settings: [Change] }
        return try await send("api/v1/settings", method: "PUT", body: Body(settings: [Change(key: key, value: value)]))
    }
}
