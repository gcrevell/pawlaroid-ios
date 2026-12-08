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
