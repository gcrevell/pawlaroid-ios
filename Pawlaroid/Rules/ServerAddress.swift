import Foundation

struct ServerAddress: Equatable, Sendable {
    enum Refusal: Error, Equatable, Sendable {
        case empty
        case invalid
        case unsupportedScheme
        case plainHTTPNotLocal(host: String)
        case userInfo
        case path
        case query
        case fragment
    }

    let origin: String
    let isLocal: Bool

    init(_ typed: String) throws(Refusal) {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .empty }

        let (typedScheme, rest) = Self.splitScheme(trimmed)
        if let typedScheme, typedScheme != "http", typedScheme != "https" { throw .unsupportedScheme }

        let authority = rest.prefix { !"/?#".contains($0) }
        guard authority.allSatisfy(\.isASCII), let parts = URLComponents(string: "//" + rest),
              let encodedHost = parts.encodedHost, Self.isPlainHost(encodedHost) else { throw .invalid }
        guard parts.user == nil, parts.password == nil else { throw .userInfo }
        guard parts.query == nil else { throw .query }
        guard parts.fragment == nil else { throw .fragment }
        guard parts.path.isEmpty || parts.path == "/" else { throw .path }

        let host = encodedHost.lowercased()
        isLocal = LocalHost.isLocal(host)
        let scheme = typedScheme ?? (isLocal ? "http" : "https")
        if scheme == "http", !isLocal { throw .plainHTTPNotLocal(host: host) }

        var origin = "\(scheme)://\(host)"
        if let port = try Self.port(in: rest, after: encodedHost), port != (scheme == "http" ? 80 : 443) {
            origin += ":\(port)"
        }
        self.origin = origin
    }

    private static func splitScheme(_ typed: String) -> (scheme: String?, rest: String) {
        guard let separator = typed.range(of: "://") else { return (nil, typed) }
        let scheme = typed[..<separator.lowerBound]
        guard !scheme.isEmpty, scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
            return (nil, typed)
        }
        return (scheme.lowercased(), String(typed[separator.upperBound...]))
    }

    private static func isPlainHost(_ host: String) -> Bool {
        if host.hasPrefix("[") {
            // Brackets hold only an IPv6 address. URLSession drops them, so [134744072] would reach 8.8.8.8.
            let literal = host.dropFirst().dropLast()
            return host.hasSuffix("]") && literal.contains(":") && literal.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." }
        }
        return !host.isEmpty && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }
    }

    private static func port(in rest: String, after host: String) throws(Refusal) -> Int? {
        let afterHost = rest.prefix { !"/?#".contains($0) }.dropFirst(host.count)
        if afterHost.isEmpty { return nil }
        guard afterHost.first == ":" else { throw .invalid }
        let digits = afterHost.dropFirst()
        if digits.isEmpty { return nil }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let port = Int(digits), (1...65535).contains(port) else {
            throw .invalid
        }
        return port
    }
}

extension String {
    var withoutScheme: String { replacing(/^https?:\/\//, with: "") }
}
