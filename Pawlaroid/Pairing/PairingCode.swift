struct PairingCode: Hashable, Sendable {
    private static let length = 12
    private static let alphabet = Set("23456789ABCDEFGHJKLMNPQRSTUVWXYZ".unicodeScalars)

    /// The 12 characters the server takes, with no dashes.
    let value: String

    init?(_ text: String) {
        let kept = text.uppercased().unicodeScalars.filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
        guard kept.count == Self.length, kept.allSatisfy(Self.alphabet.contains) else { return nil }
        value = String(kept)
    }

    var display: String {
        "\(value.prefix(4))-\(value.dropFirst(4).prefix(4))-\(value.suffix(4))"
    }
}
