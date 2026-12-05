struct PairingCode: Hashable, Sendable {
    static let length = 12
    private static let alphabet = Set("23456789ABCDEFGHJKLMNPQRSTUVWXYZ".unicodeScalars)

    /// The 12 characters the server is sent.
    let value: String

    init?(_ text: String) {
        let kept = text.uppercased().unicodeScalars.filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
        guard kept.count == Self.length, kept.allSatisfy(Self.alphabet.contains) else { return nil }
        value = String(String.UnicodeScalarView(kept))
    }

    /// The code in three groups of four, like `7KQ2-M9XD-PL4R`.
    var display: String {
        stride(from: 0, to: Self.length, by: 4)
            .map { start in
                let from = value.index(value.startIndex, offsetBy: start)
                return String(value[from..<value.index(from, offsetBy: 4)])
            }
            .joined(separator: "-")
    }
}
