import Foundation
import Testing
@testable import Pawlaroid

struct BackupSettingsTests {
    private static let switches: [(SettingKey, KeyPath<BackupSettings, Bool> & Sendable)] = [
        (.livePhotoVideos, \.livePhotoVideos), (.rawWithJpeg, \.rawWithJpeg), (.allBurstFrames, \.allBurstFrames),
        (.hiddenPhotos, \.hiddenPhotos), (.videos, \.videos), (.screenRecordings, \.screenRecordings),
        (.screenshots, \.screenshots), (.keepOlderEdits, \.keepOlderEdits),
    ]

    private func decode(_ json: String = answerJSON) throws -> BackupSettings {
        try JSONDecoder().decode(BackupSettings.self, from: Data(json.utf8))
    }

    private func decode(replacing old: String, with new: String) throws -> BackupSettings {
        try #require(answerJSON.contains(old))
        return try decode(answerJSON.replacing(old, with: new))
    }

    private func setting(_ key: SettingKey, in settings: BackupSettings) throws -> Setting {
        try #require(settings.sections.flatMap(\.settings).first { $0.key == key })
    }

    @Test("The server's answer decodes with every section and setting, in its order")
    func decodesEverySection() throws {
        let sections = try decode().sections
        #expect(sections.map(\.id) == ["files", "uploads", "sync"])
        #expect(sections.map(\.name) == ["Files", "Uploads", "Sync"])
        #expect(sections.map(\.icon) == ["folder", "upload", "refresh"])
        #expect(sections.map(\.adminOnly) == [true, false, false])
        #expect(sections.last?.description == "Applies to every device on your account.")
        #expect(sections.flatMap(\.settings).map(\.key) == SettingKey.allCases)
    }

    @Test("Each type keeps its texts, limits, choices and value")
    func decodesEveryType() throws {
        let settings = try decode()
        let photoPath = try setting(.photoPath, in: settings)
        #expect(photoPath.type == .photoPath)
        #expect(photoPath.value == .text("{USER_ID}/{YYYY}/{MM}/{FILENAME}"))

        let largestFile = try setting(.maxFileSizeBytes, in: settings)
        #expect(largestFile.type == .number)
        #expect(largestFile.min == 1_073_741_824)
        #expect(largestFile.max == nil)
        #expect(largestFile.step == 10_737_418_240)
        #expect(largestFile.unit == "bytes")

        let recordings = try setting(.screenRecordings, in: settings)
        #expect(recordings.type == .boolean)
        #expect(recordings.name == "Screen recordings")
        #expect(recordings.description == nil)
        #expect(recordings.disabledWhen == .init(key: "videos", is: .bool(false), message: "Skipped while Videos is off."))
        #expect(try setting(.keepOlderEdits, in: settings).disabledWhen?.is == .text("original"))

        let edits = try setting(.edits, in: settings)
        #expect(edits.type == .dropdown)
        #expect(edits.options?.map(\.value) == ["both", "edit", "original"])
        #expect(edits.options?.first == .init(value: "both", name: "Original and edit", description: "Both stay on the server", warning: nil))
        #expect(edits.options?[1].warning?.hasPrefix("Once an edit is stored") == true)

        let fullSync = try setting(.fullSyncDays, in: settings)
        #expect(fullSync.max == 90)
        #expect(fullSync.info?.hasPrefix("Backups normally check") == true)
    }

    @Test("A value shows with its unit, a size in GiB, and a choice by its name", arguments: [
        (SettingKey.photoPath, "{USER_ID}/{YYYY}/{MM}/{FILENAME}"), (.maxFileSizeBytes, "100 GiB"),
        (.edits, "Just the edit"), (.fullSyncDays, "14 days"),
    ])
    func shownValues(key: SettingKey, shown: String) throws {
        #expect(try setting(key, in: decode()).shownValue == shown)
    }

    @Test("The typed values are the server's")
    func typedValues() throws {
        let settings = try decode()
        for (key, path) in Self.switches { #expect(settings[keyPath: path] == false, "\(key)") }
        #expect(settings.maxFileSizeBytes == 107_374_182_400)
        #expect(settings.edits == .edit)
        #expect(settings.fullSyncDays == 14)
    }

    @Test("A setting with an unknown type or key is left out, and the rest still decode", arguments: [
        (#""key":"videos","type":"boolean""#, #""key":"videos","type":"schedule""#),
        (#""key":"videos","type":"boolean""#, #""key":"slowMotion","type":"boolean""#),
        (#""name":"Videos","value":false"#, #""name":"Videos","value":{"from":"9:00"}"#),
    ])
    func leavesOutTheUnknown(old: String, new: String) throws {
        let settings = try decode(replacing: old, with: new)
        #expect(settings.sections.flatMap(\.settings).map(\.key) == SettingKey.allCases.filter { $0 != .videos })
        #expect(settings.videos)
        #expect(!settings.screenshots)
    }

    @Test("A section with no setting the app knows is left out")
    func leavesOutAnEmptySection() throws {
        let settings = try decode(replacing: #""key":"fullSyncDays""#, with: #""key":"syncTime""#)
        #expect(settings.sections.map(\.id) == ["files", "uploads"])
    }

    @Test("A missing switch falls back to on, and the others keep their value", arguments: switches.map(\.0))
    func missingSwitch(missing: SettingKey) throws {
        let settings = try decode(replacing: #""key":"\#(missing.rawValue)","type""#, with: #""key":"unknown","type""#)
        for (key, path) in Self.switches { #expect(settings[keyPath: path] == (key == missing), "\(key)") }
    }

    @Test("With no settings at all, the rest fall back to the server's defaults too")
    func missingSettings() throws {
        let settings = try decode(#"{"settings":[]}"#)
        #expect(settings.maxFileSizeBytes == 53_687_091_200)
        #expect(settings.edits == .both)
        #expect(settings.fullSyncDays == 7)
    }

    @Test("A choice for Edits the app doesn't know backs up both")
    func unknownEditsChoice() throws {
        #expect(try decode(replacing: #"],"value":"edit"}"#, with: #"],"value":"newest"}"#).edits == .both)
    }
}

/// A real answer, from a server where every value the backup reads was changed from its default.
private let answerJSON = #"""
    {"settings":[{"id":"backup","name":"Backup settings","icon":"upload","sections":[
    {"id":"files","name":"Files","icon":"folder","description":"How the server stores photos from every account.","adminOnly":true,"settings":[
    {"key":"photoPath","type":"photoPath","name":"Photo path","description":"Where each photo is saved, including its filename. Type text or add variables, and use / to make a folder.","value":"{USER_ID}/{YYYY}/{MM}/{FILENAME}"},
    {"key":"maxFileSizeBytes","type":"number","min":1073741824,"step":10737418240,"unit":"bytes","name":"Largest file","description":"The server refuses anything bigger.","value":107374182400}]},
    {"id":"uploads","name":"Uploads","icon":"upload","description":"What every device on your account backs up. Turning a type off only stops new uploads.","settings":[
    {"key":"livePhotoVideos","type":"boolean","name":"Live Photo videos","value":false},
    {"key":"rawWithJpeg","type":"boolean","name":"RAW alongside JPEG","description":"The RAW of a RAW and JPEG pair. When off, only the JPEG is backed up. ProRAW isn't affected.","value":false},
    {"key":"allBurstFrames","type":"boolean","name":"Every burst frame","description":"When off, only the cover frame and the frames you kept.","value":false},
    {"key":"hiddenPhotos","type":"boolean","name":"Hidden photos","info":"iOS doesn't show other apps a Hidden album that needs Face ID to open, so its photos can't be backed up. Turning this on backs up hidden photos only when the album isn't locked.","value":false},
    {"key":"videos","type":"boolean","name":"Videos","value":false},
    {"key":"screenRecordings","type":"boolean","name":"Screen recordings","disabledWhen":{"key":"videos","is":false,"message":"Skipped while Videos is off."},"value":false},
    {"key":"screenshots","type":"boolean","name":"Screenshots","value":false},
    {"key":"edits","type":"dropdown","name":"Edits","description":"What to back up once a photo is edited.","options":[{"value":"both","name":"Original and edit","description":"Both stay on the server"},{"value":"edit","name":"Just the edit","description":"It replaces the original","warning":"Once an edit is stored, its original is deleted from the server. That includes ProRAW originals."},{"value":"original","name":"Just the original","description":"Edits aren't backed up"}],"value":"edit"},
    {"key":"keepOlderEdits","type":"boolean","name":"Keep older edits","description":"When off, a new edit replaces the last one, and reverting a photo deletes its edit from the server.","disabledWhen":{"key":"edits","is":"original","message":"Edits aren't being backed up."},"value":false}]},
    {"id":"sync","name":"Sync","icon":"refresh","description":"Applies to every device on your account.","settings":[
    {"key":"fullSyncDays","type":"number","min":1,"max":90,"unit":"days","name":"Full sync interval","description":"How often each device checks its whole library against the server.","info":"Backups normally check only new and changed photos. A full sync compares the whole library with the server and uploads anything that's missing.","value":14}]}]}]}
    """#
