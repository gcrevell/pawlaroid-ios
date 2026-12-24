import Foundation

enum APIError: Error, Equatable, Sendable {
    case notPawlaroid
    case unreachable
    case unauthorized(String?)
    case rateLimited(String?)
    case rejected(String?, status: Int, code: String? = nil)
    case server(String?, status: Int, code: String? = nil)

    /// Whether nothing answered, or only a proxy in front of the server did.
    var isLostServer: Bool {
        switch self {
        case .unreachable, .notPawlaroid, .server(_, status: 502...504, _): true
        default: false
        }
    }

    var message: String {
        switch self {
        case .notPawlaroid:
            "This address doesn't answer like a Pawlaroid server. Check the address and try again."
        case .unreachable:
            "Couldn't reach the server. Check the address and your connection, then try again."
        case .unauthorized(let text):
            text ?? "The server didn't accept this sign-in. Sign in again."
        case .rateLimited(let text):
            text ?? "Too many attempts. Wait a few minutes, then try again."
        case .rejected(let text, _, _):
            text ?? "The server didn't accept that request. Check what you entered and try again."
        case .server(let text, _, _):
            text ?? "The server ran into a problem. Try again in a moment."
        }
    }
}
