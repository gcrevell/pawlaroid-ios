import Foundation

struct PairLink: Equatable, Sendable {
    enum Refusal: Error, Equatable, Sendable {
        case server(ServerAddress.Refusal)
        case serverWithoutScheme
        case missingCode
        case invalidCode
    }

    let server: ServerAddress
    let code: PairingCode

    /// Returns nil when `url` isn't a `pawlaroid://pair` link, and throws when it is one that can't be used.
    init?(_ url: URL) throws(Refusal) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "pawlaroid", parts.host?.lowercased() == "pair" else { return nil }
        let items = parts.queryItems ?? []

        let serverText = items.first { $0.name == "server" }?.value ?? ""
        let isBlank = serverText.allSatisfy(\.isWhitespace)
        guard isBlank || serverText.contains("://") else { throw .serverWithoutScheme }
        do {
            server = try ServerAddress(serverText)
        } catch {
            throw .server(error)
        }

        guard let codeText = items.first(where: { $0.name == "code" })?.value, !codeText.isEmpty else { throw .missingCode }
        guard let code = PairingCode(codeText) else { throw .invalidCode }
        self.code = code
    }

    init?(_ text: String) throws(Refusal) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        try self.init(url)
    }
}
