import Foundation

struct BackupSettings: Equatable, Sendable {
    struct Section: Equatable, Sendable {
        let id: String
        let name: String
        let icon: String
        let description: String
        let adminOnly: Bool
        var settings: [Setting]
    }

    enum Edits: String, Sendable {
        case both, edit, original
    }

    var sections: [Section]

    subscript(key: SettingKey) -> SettingValue? {
        sections.lazy.flatMap(\.settings).first { $0.key == key }?.value
    }

    mutating func set(_ key: SettingKey, to value: SettingValue) {
        for section in sections.indices {
            for index in sections[section].settings.indices where sections[section].settings[index].key == key {
                sections[section].settings[index].value = value
            }
        }
    }

    var maxFileSizeBytes: Int { self[.maxFileSizeBytes]?.number ?? 50 * 1024 * 1024 * 1024 }
    var livePhotoVideos: Bool { self[.livePhotoVideos]?.bool ?? true }
    var rawWithJpeg: Bool { self[.rawWithJpeg]?.bool ?? true }
    var allBurstFrames: Bool { self[.allBurstFrames]?.bool ?? true }
    var hiddenPhotos: Bool { self[.hiddenPhotos]?.bool ?? true }
    var videos: Bool { self[.videos]?.bool ?? true }
    var screenRecordings: Bool { self[.screenRecordings]?.bool ?? true }
    var screenshots: Bool { self[.screenshots]?.bool ?? true }
    var edits: Edits { self[.edits]?.text.flatMap(Edits.init) ?? .both }
    var keepOlderEdits: Bool { self[.keepOlderEdits]?.bool ?? true }
    var fullSyncDays: Int { self[.fullSyncDays]?.number ?? 7 }
}

extension BackupSettings: Decodable {
    init(from decoder: any Decoder) throws {
        struct Answer: Decodable {
            struct Group: Decodable { let sections: [Section] }
            let settings: [Group]
        }
        sections = try Answer(from: decoder).settings.flatMap(\.sections).filter { !$0.settings.isEmpty }
    }
}

extension BackupSettings.Section: Decodable {
    private enum CodingKeys: CodingKey { case id, name, icon, description, adminOnly, settings }

    private struct Known: Decodable {
        let setting: Setting?
        init(from decoder: any Decoder) { setting = try? Setting(from: decoder) }
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        icon = try values.decode(String.self, forKey: .icon)
        description = try values.decode(String.self, forKey: .description)
        adminOnly = try values.decodeIfPresent(Bool.self, forKey: .adminOnly) ?? false
        settings = try values.decode([Known].self, forKey: .settings).compactMap(\.setting)
    }
}
