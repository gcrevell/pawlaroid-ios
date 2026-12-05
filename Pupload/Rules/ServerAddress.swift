import Foundation

struct ServerAddress: Equatable, Sendable {
    enum Refusal: Error, Equatable, Sendable {
        case empty
        case invalid
        case unsupportedScheme
        case plainHTTPNotLocal
        case userInfo
        case path
        case query
        case fragment
    }

    let origin: String

    init(_ typed: String) throws(Refusal) {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .empty }

        let (typedScheme, rest) = Self.splitScheme(trimmed)
        if let typedScheme, typedScheme != "http", typedScheme != "https" { throw .unsupportedScheme }

        guard let parts = URLComponents(string: "//" + rest), let host = parts.host?.lowercased(), !host.isEmpty else {
            throw .invalid
        }
        guard parts.port.map({ (1...65535).contains($0) }) ?? true else { throw .invalid }
        guard parts.user == nil, parts.password == nil else { throw .userInfo }
        guard parts.query == nil else { throw .query }
        guard parts.fragment == nil else { throw .fragment }
        guard parts.path.isEmpty || parts.path == "/" else { throw .path }

        let isLocal = LocalHost.isLocal(host)
        let scheme = typedScheme ?? (isLocal ? "http" : "https")
        if scheme == "http", !isLocal { throw .plainHTTPNotLocal }

        origin = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }

    private static func splitScheme(_ typed: String) -> (scheme: String?, rest: String) {
        guard let separator = typed.range(of: "://") else { return (nil, typed) }
        let scheme = typed[..<separator.lowerBound]
        guard !scheme.isEmpty, scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
            return (nil, typed)
        }
        return (scheme.lowercased(), String(typed[separator.upperBound...]))
    }
}
