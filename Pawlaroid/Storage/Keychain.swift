import Foundation
import Security

struct Keychain: Sendable, Equatable {
    let service: String
    let account: String

    func read() throws -> Data? {
        var result: CFTypeRef?
        let query = baseQuery.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status, "SecItemCopyMatching")
        return result as? Data
    }

    func write(_ data: Data) throws {
        let attributes: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updated != errSecItemNotFound {
            try check(updated, "SecItemUpdate")
            return
        }
        try check(SecItemAdd(baseQuery.merging(attributes) { $1 } as CFDictionary, nil), "SecItemAdd")
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        if status != errSecItemNotFound { try check(status, "SecItemDelete") }
    }

    private var baseQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    private func check(_ status: OSStatus, _ call: String) throws {
        if status != errSecSuccess { throw KeychainError(call: call, status: status) }
    }
}

struct KeychainError: Error, Sendable, LocalizedError {
    let call: String
    let status: OSStatus

    var errorDescription: String? {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "Keychain \(call) failed: \(reason) (\(status))"
    }
}
