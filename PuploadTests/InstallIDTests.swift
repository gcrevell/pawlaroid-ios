import Foundation
import Security
import Testing
@testable import Pupload

@Suite(.serialized)
struct InstallIDTests {
    let keychain = Keychain(service: "com.pupload.Pupload.tests", account: "installId")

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

    @Test("The item stays available after first unlock, on this device only")
    func accessibilityIsKept() throws {
        try keychain.delete()
        defer { try? keychain.delete() }

        try keychain.write(Data("one".utf8))
        try keychain.write(Data("two".utf8))

        var result: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychain.service,
            kSecAttrAccount: keychain.account,
            kSecReturnAttributes: true,
        ]
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let attributes = try #require(result as? [String: Any])
        #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test("A Keychain failure names the call and the reason")
    func errorText() {
        let error = KeychainError(call: "SecItemAdd", status: errSecMissingEntitlement)
        let text = error.localizedDescription
        #expect(text.contains("SecItemAdd"))
        #expect(text.contains("-34018"))
    }
}
