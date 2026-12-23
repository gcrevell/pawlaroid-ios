import Foundation

struct StoredAsset: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        let type: String
        let sha256: String
    }

    let id: Int
    let cloudId: String?
    let localId: String
    let modifiedAt: Date?
    let files: [File]
}
