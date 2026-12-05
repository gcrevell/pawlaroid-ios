import Foundation

struct InstallID: Sendable {
    var keychain = Keychain(service: "com.pupload.Pupload", account: "installId")

    func read() throws -> String {
        if let data = try keychain.read(),
           let stored = String(data: data, encoding: .utf8),
           UUID(uuidString: stored) != nil {
            return stored
        }
        let made = UUID().uuidString
        try keychain.write(Data(made.utf8))
        return made
    }
}
