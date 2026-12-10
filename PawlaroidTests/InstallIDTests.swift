import Foundation
import Security
import Testing
@testable import Pawlaroid

@Suite(.serialized)
struct InstallIDTests {
    let keychain = Keychain(service: "com.pawlaroid.Pawlaroid.tests", account: "installId")

    @Test("The install ID is made once and read back the same")
    func madeOnceAndReadBack() throws {
        try keychain.delete()
        defer { try? keychain.delete() }
        let installID = InstallID(keychain: keychain)

        let first = try installID.read()
        let second = try installID.read()

        #expect(UUID(uuidString: first) != nil)
        #expect(second == first)
        #expect(try keychain.read() == Data(first.utf8))
    }

    @Test("A stored value that isn't a UUID is replaced")
    func replacesAnInvalidValue() throws {
        try keychain.delete()
        defer { try? keychain.delete() }
        try keychain.write(Data("not a uuid".utf8))

        let id = try InstallID(keychain: keychain).read()

        #expect(UUID(uuidString: id) != nil)
    }

    @Test("A stored UUID with trailing junk is read back in its canonical form")
    func canonicalForm() throws {
        try keychain.delete()
        defer { try? keychain.delete() }
        let uuid = UUID().uuidString
        try keychain.write(Data((uuid + "\0").utf8))

        #expect(try InstallID(keychain: keychain).read() == uuid)
    }

    @Test("Writing over an existing item replaces its value")
    func writeReplaces() throws {
        try keychain.delete()
        defer { try? keychain.delete() }

        try keychain.write(Data("one".utf8))
        try keychain.write(Data("two".utf8))

        #expect(try keychain.read() == Data("two".utf8))
    }

    @Test("Reading or deleting an item that isn't there is not an error")
    func missingItem() throws {
        try keychain.delete()
        #expect(try keychain.read() == nil)
        try keychain.delete()
    }

    @Test("A new item is available after first unlock, on this device only")
    func addSetsAccessibility() throws {
        try keychain.delete()
        defer { try? keychain.delete() }

        try keychain.write(Data("one".utf8))

        #expect(try accessibility() == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test("Writing over an item made with other accessibility fixes it")
    func updateSetsAccessibility() throws {
        try keychain.delete()
        defer { try? keychain.delete() }
        let seed: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychain.service,
            kSecAttrAccount: keychain.account,
            kSecValueData: Data("one".utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlocked,
        ]
        #expect(SecItemAdd(seed as CFDictionary, nil) == errSecSuccess)

        try keychain.write(Data("two".utf8))

        #expect(try accessibility() == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect(try keychain.read() == Data("two".utf8))
    }

    private func accessibility() throws -> String? {
        var result: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychain.service,
            kSecAttrAccount: keychain.account,
            kSecReturnAttributes: true,
        ]
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let attributes = try #require(result as? [String: Any])
        return attributes[kSecAttrAccessible as String] as? String
    }

    @Test("A Keychain failure names the call and the reason")
    func errorText() {
        let error = KeychainError(call: "SecItemAdd", status: errSecMissingEntitlement)
        let text = error.localizedDescription
        #expect(text.contains("SecItemAdd"))
        #expect(text.contains("-34018"))
    }

    @MainActor
    @Test("The install ID is kept through sign-out")
    func keptThroughSignOut() async throws {
        let sessionKeychain = Keychain(service: "com.pawlaroid.Pawlaroid.tests.signout", account: "session")
        let installKeychain = Keychain(service: "com.pawlaroid.Pawlaroid.tests.signout", account: "installId")
        try sessionKeychain.delete()
        try installKeychain.delete()
        defer {
            try? sessionKeychain.delete()
            try? installKeychain.delete()
        }
        let store = KeychainSessionStore(keychain: sessionKeychain)
        try store.save(SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 7, deviceName: "Work iPhone"))
        let model = AppModel(sessionStore: store) { _, _ in SignOutServer() }
        let installID = InstallID(keychain: installKeychain)
        let before = try installID.read()

        await model.signOut()

        #expect(try installID.read() == before)
        #expect(try store.read() == nil)
    }
}

private struct SignOutServer: ServerAPI {
    func info() async throws -> ServerInfo { throw APIError.notPawlaroid }
    func me() async throws -> User { throw APIError.notPawlaroid }
    func signIn(username: String, password: String, device: DeviceBody) async throws -> SignInAnswer { throw APIError.notPawlaroid }
    func signIn(pairingCode: PairingCode, device: DeviceBody) async throws -> SignInAnswer { throw APIError.notPawlaroid }
    func signOut() async throws {}
}
