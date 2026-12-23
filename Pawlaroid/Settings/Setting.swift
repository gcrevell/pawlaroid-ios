import Foundation

struct Setting: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case boolean, number, dropdown, photoPath
    }

    struct Option: Decodable, Equatable, Sendable {
        let value: String
        let name: String
        let description: String
        let warning: String?
    }

    struct DisabledWhen: Decodable, Equatable, Sendable {
        let key: String
        let `is`: SettingValue
        let message: String
    }

    let key: SettingKey
    let type: Kind
    let name: String
    let description: String?
    let info: String?
    let disabledWhen: DisabledWhen?
    let min: Int?
    let max: Int?
    let step: Int?
    let unit: String?
    let options: [Option]?
    var value: SettingValue

    var pickedOption: Option? { options?.first { .text($0.value) == value } }

    var shownValue: String {
        switch value {
        case .bool(let bool): bool ? "On" : "Off"
        case .number(let bytes) where unit == "bytes": "\((Double(bytes) / 1_073_741_824).formatted()) GiB"
        case .number(let number): number.formatted() + (unit.map { " \($0)" } ?? "")
        case .text(let text): pickedOption?.name ?? text
        }
    }
}

enum SettingKey: String, Codable, CaseIterable, Sendable {
    case photoPath, maxFileSizeBytes
    case livePhotoVideos, rawWithJpeg, allBurstFrames, hiddenPhotos, videos, screenRecordings, screenshots, edits, keepOlderEdits
    case fullSyncDays
}

enum SettingValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case number(Int)
    case text(String)

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? value.decode(Int.self) {
            self = .number(number)
        } else {
            self = .text(try value.decode(String.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .bool(let bool): try value.encode(bool)
        case .number(let number): try value.encode(number)
        case .text(let text): try value.encode(text)
        }
    }

    var bool: Bool? { if case .bool(let bool) = self { bool } else { nil } }
    var number: Int? { if case .number(let number) = self { number } else { nil } }
    var text: String? { if case .text(let text) = self { text } else { nil } }
}
