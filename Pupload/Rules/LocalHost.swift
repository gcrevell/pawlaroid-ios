enum LocalHost: Sendable {
    static func isLocal(_ host: String) -> Bool {
        var bytes = Array(host.lowercased().utf8)
        if bytes.last == dot { bytes.removeLast() }
        if bytes.contains(colon) { return isLocalIPv6(bytes) }
        if let octets = ipv4Octets(bytes) { return isLocalIPv4(first: octets[0], second: octets[1]) }
        return bytes.ends(with: Array(".local".utf8)) || !bytes.contains(dot)
    }

    private static let dot = UInt8(ascii: ".")
    private static let colon = UInt8(ascii: ":")

    private static func ipv4Octets(_ bytes: [UInt8]) -> [Int]? {
        let parts = bytes.split(separator: dot, omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy({ (48...57).contains($0) }) else { return nil }
            octets.append(part.reduce(0) { $0 * 10 + Int($1 - 48) })
        }
        return octets
    }

    private static func isLocalIPv4(first: Int, second: Int) -> Bool {
        first == 10
            || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168)
            || (first == 169 && second == 254)
    }

    private static func isLocalIPv6(_ bytes: [UInt8]) -> Bool {
        var bytes = bytes
        if let bracket = bytes.firstIndex(of: UInt8(ascii: "[")) { bytes.remove(at: bracket) }
        // Read like the server's parseInt: the first group's leading hex digits, keeping the low 16 bits.
        let group = bytes.prefix { $0 != colon }
        let digits = group.prefix { Character(UnicodeScalar($0)).isHexDigit }
        guard !digits.isEmpty else { return false }
        let value = digits.suffix(4).reduce(0) { $0 * 16 + (Character(UnicodeScalar($1)).hexDigitValue ?? 0) }
        return value & 0xfe00 == 0xfc00 || value & 0xffc0 == 0xfe80
    }
}

private extension Array where Element == UInt8 {
    func ends(with suffix: [UInt8]) -> Bool {
        count >= suffix.count && self[(count - suffix.count)...].elementsEqual(suffix)
    }
}
