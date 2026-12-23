import Foundation

protocol AssetAPI: Sendable {
    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset]
    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset
    func allAssets() async throws -> [StoredAsset]
}

struct DeclaredAsset: Equatable, Sendable {
    struct MissingFile: Decodable, Equatable, Sendable {
        let type: AssetDescription.FileType
        let sha256: String
    }

    let id: Int
    let missing: [MissingFile]
}

extension APIClient: AssetAPI {
    private static let maxLookupIds = 500

    func lookup(cloudIds: [String], localIds: [String]) async throws -> [StoredAsset] {
        struct Body: Encodable { let cloudIds: [String], localIds: [String] }
        struct Answer: Decodable { let assets: [StoredAsset] }
        var found: [StoredAsset] = []
        for start in stride(from: 0, to: cloudIds.count + localIds.count, by: Self.maxLookupIds) {
            let cloud = Array(cloudIds.dropFirst(start).prefix(Self.maxLookupIds))
            let local = Array(localIds.dropFirst(max(0, start - cloudIds.count)).prefix(Self.maxLookupIds - cloud.count))
            let answer: Answer = try await send("api/v1/assets/lookup", method: "POST", body: Body(cloudIds: cloud, localIds: local))
            found += answer.assets
        }
        return found
    }

    func declare(_ asset: AssetDescription) async throws -> DeclaredAsset {
        struct Answer: Decodable {
            struct Asset: Decodable { let id: Int }
            let asset: Asset
            let missing: [DeclaredAsset.MissingFile]
        }
        let answer: Answer = try await send("api/v1/assets", method: "POST", body: asset)
        return DeclaredAsset(id: answer.asset.id, missing: answer.missing)
    }

    func allAssets() async throws -> [StoredAsset] {
        struct Answer: Decodable { let assets: [StoredAsset] }
        let answer: Answer = try await send("api/v1/assets", over: fullListSession)
        return answer.assets
    }
}
