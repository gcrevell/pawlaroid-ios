import Foundation

enum APIError: Error, Equatable, Sendable {
    case notPupload
    case unreachable
    case unauthorized(String?)
    case rateLimited(String?)
    case rejected(String?)
    case server(String?)

    var message: String {
        switch self {
        case .notPupload:
            "This address doesn't answer like a Pupload server. Check the address and try again."
        case .unreachable:
            "Couldn't reach the server. Check the address, and that this device is on the same network, then try again."
        case .unauthorized(let text):
            text ?? "The server didn't accept this sign-in. Sign in again."
        case .rateLimited(let text):
            text ?? "Too many attempts. Wait a few minutes, then try again."
        case .rejected(let text):
            text ?? "The server didn't accept that request. Check what you entered and try again."
        case .server(let text):
            text ?? "The server ran into a problem. Try again in a moment."
        }
    }
}
