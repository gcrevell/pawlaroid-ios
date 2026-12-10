extension PairLink.Refusal {
    var title: String { "This pairing link can't be used" }

    var message: String {
        switch self {
        case .server(.plainHTTPNotLocal(let host)):
            "It points at \(host) over plain http, which only works for a local address. Set up https on the server, then make a new code on the Devices page."
        case .server(.path), .server(.query), .server(.fragment), .server(.userInfo):
            "Its server should be only an address, with no username, path, query or #. \(Self.newCode)"
        case .server(.empty): "It has no server. \(Self.newCode)"
        case .server(.invalid), .server(.unsupportedScheme), .serverWithoutScheme:
            "Its server isn't an http:// or https:// address. \(Self.newCode)"
        case .missingCode: "It has no pairing code. \(Self.newCode)"
        case .invalidCode: "Its pairing code isn't 12 letters and numbers. \(Self.newCode)"
        }
    }

    private static let newCode = "Make a new code on the Devices page."
}
