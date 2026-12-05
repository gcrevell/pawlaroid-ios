import Foundation

struct ServerInfo: Codable, Equatable, Sendable {
    let version: String
    let setupNeeded: Bool
}
