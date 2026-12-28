import Observation

/// How much iOS has sent of the files it's uploading, and how much of the next photo has come from iCloud.
@MainActor @Observable
final class UploadProgress {
    private(set) var sent: [Int: (upload: Upload, bytes: Int)] = [:]

    /// From 0 to 1.
    var downloaded = 0.0

    func record(_ upload: Upload, bytes: Int) { sent[upload.id] = (upload, bytes) }

    /// Call it once the store has the file's new state, or its photo's percentage drops for a moment.
    func forget(_ upload: Upload) { sent[upload.id] = nil }

    /// Each photo counts for 200 percent: 100 to get it from iCloud, and 100 to send it.
    func percents(for status: BackupStatus, in store: BackupStore) async -> (done: Int, total: Int) {
        let photos = try? await store.uploads(localIds: Array(Set(sent.values.map(\.upload.localId))))
        let sending = (photos ?? [:]).values.filter { $0.contains { $0.state == .uploading } }.map(percent)
        let done = status[.uploaded] * 200 + status[.uploading] * 100 + sending.reduce(0, +) + Int(downloaded * 100)
        return (min(done, status.total * 200), status.total * 200)
    }

    /// Rounded down. Bytes count only for the same try of the same file, so one that starts over counts from zero.
    func percent(of uploads: [Upload]) -> Int {
        let bytes = uploads.map { upload in
            switch upload.state {
            case .uploaded: upload.file.size
            case .uploading: sent[upload.id].map { $0.upload == upload ? min($0.bytes, upload.file.size) : 0 } ?? 0
            case .queued, .failed: 0
            }
        }
        return bytes.reduce(0, +) * 100 / max(uploads.map(\.file.size).reduce(0, +), 1)
    }
}
