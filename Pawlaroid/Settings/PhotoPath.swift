struct PhotoPath: Equatable, Sendable {
    struct Variable: Equatable, Sendable {
        let value: String
        let name: String
        let example: String
    }

    struct Part: Equatable, Sendable {
        let text: String
        let variable: Variable?
    }

    static let variables = [
        Variable(value: "{USER_ID}", name: "User ID", example: "1"),
        Variable(value: "{USER_NAME}", name: "Username", example: "alex"),
        Variable(value: "{YYYY}", name: "Year taken", example: "2026"),
        Variable(value: "{MM}", name: "Month taken", example: "12"),
        Variable(value: "{DD}", name: "Day taken", example: "06"),
        Variable(value: "{FILENAME}", name: "Original filename", example: "IMG_1234"),
        Variable(value: "{ASSET_ID}", name: "Photo's ID on the server", example: "5821"),
    ]
    private static let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._/-".unicodeScalars)

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var parts: [Part] {
        var parts: [Part] = []
        var end = text.startIndex
        func add(_ part: Substring) {
            guard !part.isEmpty else { return }
            let text = String(part)
            parts.append(Part(text: text, variable: Self.variables.first { $0.value == text }))
        }
        for match in text.matches(of: /\{[^{}]*\}/.matchingSemantics(.unicodeScalar)) {
            add(text[end..<match.range.lowerBound])
            add(text[match.range])
            end = match.range.upperBound
        }
        add(text[end...])
        return parts
    }

    var problem: String? {
        // The server counts UTF-16 units.
        if text.utf16.count > 200 { return "The path can't be longer than 200 characters." }
        let usesOnlyAllowed = parts.allSatisfy { $0.variable != nil || $0.text.unicodeScalars.allSatisfy(Self.allowed.contains) }
        if text.isEmpty || text.hasPrefix("/") || text.contains("..") || !usesOnlyAllowed {
            return "Use only the variables below, letters, numbers, spaces and . _ - /. It can't start with / or contain two dots in a row."
        }
        let names = text.split(separator: "/", omittingEmptySubsequences: false)
        if names.contains(where: { Self.trimmed($0).isEmpty }) {
            return "Each folder and file name needs more than dots and spaces, so the path can't have // or end with /."
        }
        // The server keeps unfinished uploads there, and some disks drop trailing dots and spaces or ignore case.
        if names.count > 1, Self.trimmed(names[0]).lowercased() == ".incoming" {
            return "The path can't start with the folder .incoming, which Pawlaroid uses itself."
        }
        return nil
    }

    var warning: String? {
        if parts.contains(where: { ["{USER_ID}", "{USER_NAME}"].contains($0.variable?.value) }) { return nil }
        return "Everyone's photos will share the same folders. Add {USER_ID} or {USER_NAME} to keep each account's apart."
    }

    var example: String {
        let filled = parts.map { $0.variable?.example ?? $0.text }.joined()
        let names = filled.split(separator: "/", omittingEmptySubsequences: false).map(Self.trimmed)
        return "/photos/" + names.joined(separator: "/") + ".HEIC"
    }

    private static func trimmed(_ name: Substring) -> String {
        String(name.reversed().drop { $0 == " " || $0 == "." }.reversed())
    }
}
