import Foundation

struct ServerInfo: Codable, Equatable, Sendable {
    let version: String
    let setupNeeded: Bool
}

extension ServerInfo {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(String.self, forKey: .version)
        setupNeeded = try values.decodeIfPresent(Bool.self, forKey: .setupNeeded) ?? false
    }
}

struct EmptyResponse: Decodable, Sendable {}

struct User: Codable, Equatable, Sendable {
    let id: Int
    let username: String
    let isAdmin: Bool
    /// Kept as the server's text: nothing reads it, so a date format can't break decoding.
    let createdAt: String
}

struct SignInAnswer: Codable, Equatable, Sendable {
    struct Device: Codable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    let user: User
    let token: String
    let device: Device
}

struct DeviceBody: Codable, Equatable, Sendable {
    let installId: String
    let name: String
    let model: String
}
