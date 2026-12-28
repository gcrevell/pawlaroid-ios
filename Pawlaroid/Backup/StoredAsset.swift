import Foundation

struct StoredAsset: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        let type: String
        let sha256: String
        /// Whether the photo's newest description lists the file. Older servers don't say.
        var isNewest: Bool?
    }

    let id: Int
    let cloudId: String?
    let localId: String
    let modifiedAt: Date?
    let files: [File]
}

extension StoredAsset {
    /// A newer date on the server is another device's, and this one's copy has nothing to add. The server keeps milliseconds.
    func isCurrent(for modifiedAt: Date?) -> Bool {
        guard let stored = self.modifiedAt, let modifiedAt else { return self.modifiedAt == modifiedAt }
        return modifiedAt.timeIntervalSince(stored) < 0.001
    }

    func isNewer(than modifiedAt: Date?) -> Bool {
        guard let stored = self.modifiedAt, let modifiedAt else { return false }
        return stored.timeIntervalSince(modifiedAt) >= 0.001
    }

    /// Leaves out files from before the newest edit, unless this device doesn't have that edit yet. Describing its older copy
    /// wouldn't make those files the newest, so it would be described again at every backup.
    func fileTypes(for modifiedAt: Date?) -> [String] {
        files.filter { $0.isNewest != false || isNewer(than: modifiedAt) }.map(\.type)
    }
}

/// Finds a photo's asset the way the server does: by its cloud ID, or by its local ID when the asset has no cloud ID.
struct StoredAssets {
    private let byCloudId: [String: StoredAsset], byLocalId: [String: StoredAsset]

    init(_ assets: [StoredAsset]) {
        byCloudId = Dictionary(assets.compactMap { asset in asset.cloudId.map { ($0, asset) } }) { first, _ in first }
        byLocalId = Dictionary(assets.filter { $0.cloudId == nil }.map { ($0.localId, $0) }) { first, _ in first }
    }

    subscript(localId: String, cloudId: String?) -> StoredAsset? { cloudId.flatMap { byCloudId[$0] } ?? byLocalId[localId] }
}
