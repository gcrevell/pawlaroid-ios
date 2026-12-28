import Foundation

struct Upload: Equatable, Sendable {
    /// In this order, a photo's state is the highest of its files'.
    enum State: Int, Sendable {
        case uploaded = 0, queued, uploading, failed
    }

    struct File: Equatable, Sendable {
        let takenAt: Date?
        /// The photo's date when the file was exported.
        var modifiedAt: Date?
        let assetId: Int?
        let type: String
        let sha256: String
        let size: Int
        /// Its name in the store's `exports` folder, because the folder's own path can change when the app is updated.
        /// The name is unique to this export, and no two files ever share one.
        let export: String
    }

    let id: Int
    let localId: String
    let file: File
    let state: State
    let tries: Int
    /// How often an answer has made it wait for its next try. Stopping the uploads adds a try but no wait.
    var waits = 0
}
