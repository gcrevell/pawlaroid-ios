import Foundation

struct SavedSession: Codable, Sendable, Equatable {
    static let keychain = Keychain(service: "com.pawlaroid.Pawlaroid", account: "session")

    let origin: String
    let token: String
    let username: String
    let deviceId: Int
    let deviceName: String

    func save(to keychain: Keychain = SavedSession.keychain) throws {
        try keychain.write(JSONEncoder().encode(self))
    }

    static func read(from keychain: Keychain = SavedSession.keychain) throws -> SavedSession? {
        guard let data = try keychain.read() else { return nil }
        return try? JSONDecoder().decode(SavedSession.self, from: data)
    }

    static func delete(from keychain: Keychain = SavedSession.keychain) throws {
        try keychain.delete()
    }
}
