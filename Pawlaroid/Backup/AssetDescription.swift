import CryptoKit
import Foundation

struct AssetDescription: Encodable, Sendable {
    enum MediaType: String, Encodable, Sendable {
        case image, video, audio
    }

    struct Location: Encodable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    enum FileType: String, Codable, Sendable {
        case photo, video, pairedVideo, alternatePhoto
        case fullSizePhoto, fullSizeVideo, fullSizePairedVideo
        case adjustmentData
    }

    struct File: Encodable, Sendable {
        let type: FileType
        let originalFilename: String
        let uti: String
        let size: Int
        let sha256: String

        init(type: FileType, originalFilename: String, uti: String, size: Int, sha256: SHA256Digest) {
            self.type = type
            self.originalFilename = originalFilename
            self.uti = uti
            self.size = size
            self.sha256 = sha256.map { String(format: "%02x", $0) }.joined()
        }
    }

    @NullWhenNil var cloudId: String?
    let localId: String
    let originalFilename: String
    let mediaType: MediaType
    let mediaSubtypes: UInt
    @NullWhenNil var burstId: String?
    let burstSelection: UInt
    let representsBurst: Bool
    @NullWhenNil var takenAt: Date?
    @NullWhenNil var modifiedAt: Date?
    @NullWhenNil var location: Location?
    @NullWhenNil var width: Int?
    @NullWhenNil var height: Int?
    @NullWhenNil var durationMs: Int?
    let favorite: Bool
    let hidden: Bool
    let files: [File]
}

/// The server wants every field, and Swift leaves a nil one out of the JSON.
@propertyWrapper
struct NullWhenNil<Value: Encodable & Sendable>: Encodable, Sendable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}
