import Foundation

protocol SessionStore: Sendable {
    func read() throws -> SavedSession?
    func save(_ session: SavedSession) throws
    func delete() throws
}

struct KeychainSessionStore: SessionStore {
    var keychain = SavedSession.keychain

    func read() throws -> SavedSession? {
        try SavedSession.read(from: keychain)
    }

    func save(_ session: SavedSession) throws {
        try session.save(to: keychain)
    }

    func delete() throws {
        try SavedSession.delete(from: keychain)
    }
}
