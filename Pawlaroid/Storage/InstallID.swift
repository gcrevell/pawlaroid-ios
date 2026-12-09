import Foundation

struct InstallID: Sendable {
    var keychain = Keychain(service: "com.pawlaroid.Pawlaroid", account: "installId")

    func read() throws -> String {
        if let data = try keychain.read(),
           let stored = String(data: data, encoding: .utf8),
           let uuid = UUID(uuidString: stored) {
            return uuid.uuidString
        }
        let made = UUID().uuidString
        try keychain.write(Data(made.utf8))
        return made
    }
}
