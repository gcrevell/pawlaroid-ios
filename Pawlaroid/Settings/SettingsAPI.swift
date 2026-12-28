import Foundation

protocol SettingsAPI: Sendable {
    func settings() async throws -> BackupSettings
}

extension APIClient: SettingsAPI {
    func settings() async throws -> BackupSettings {
        try await send("api/v1/settings")
    }
}
