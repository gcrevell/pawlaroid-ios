import Photos
import Testing
@testable import Pawlaroid

struct BackupRulesTests {
    typealias Files = Set<PHAssetResourceType>

    private static let photo = LibraryPhoto(.image)
    private static let video = LibraryPhoto(.video)
    private static let screenshot = LibraryPhoto(.image, [.photoScreenshot, .photoHDR])
    private static let screenRecording = LibraryPhoto(.video, .videoScreenRecording)

    private static let livePhoto: Files = [.photo, .pairedVideo]
    private static let editedPhoto: Files = [.photo, .adjustmentBasePhoto, .fullSizePhoto, .adjustmentData]
    private static let editedVideo: Files = [.video, .fullSizeVideo, .adjustmentData]
    private static let editedLivePhoto: Files = [.photo, .pairedVideo, .fullSizePhoto, .fullSizePairedVideo, .adjustmentData]

    @Test("With every setting on, nothing is skipped", arguments: [photo, video, screenshot, screenRecording])
    func skipsNothing(photo: LibraryPhoto) {
        #expect(rules().settingSkipping(photo) == nil)
    }

    @Test("A setting that's off skips only its own kind", arguments: [
        (SettingKey.videos, [video, screenRecording]), (.screenRecordings, [screenRecording]), (.screenshots, [screenshot]),
        (.livePhotoVideos, []), (.rawWithJpeg, []), (.allBurstFrames, []), (.hiddenPhotos, []),
    ])
    func skipsItsKind(off: SettingKey, skipped: [LibraryPhoto]) {
        for photo in [Self.photo, Self.video, Self.screenshot, Self.screenRecording] {
            #expect(rules(off: [off]).settingSkipping(photo) == (skipped.contains(photo) ? off : nil))
        }
    }

    @Test("Videos is what skips a screen recording when both are off")
    func skipsForVideosFirst() {
        #expect(rules(off: [.videos, .screenRecordings]).settingSkipping(Self.screenRecording) == .videos)
    }

    @Test("A subtype of the other media type skips nothing")
    func ignoresOtherSubtypes() {
        let rules = rules(off: [.screenshots, .screenRecordings])
        #expect(rules.settingSkipping(LibraryPhoto(.video, .photoScreenshot)) == nil)
        #expect(rules.settingSkipping(LibraryPhoto(.image, .videoScreenRecording)) == nil)
    }

    @Test("A Live Photo's video follows Live Photo videos")
    func livePhotoVideo() {
        #expect(rules().fileTypes(from: Self.livePhoto) == Self.livePhoto)
        #expect(rules(off: [.livePhotoVideos]).fileTypes(from: Self.livePhoto) == [.photo])
        #expect(rules(off: [.livePhotoVideos]).fileTypes(from: Self.editedLivePhoto) == [.photo, .fullSizePhoto, .adjustmentData])
        #expect(rules(off: [.livePhotoVideos], edits: .edit).fileTypes(from: Self.editedLivePhoto) == [.fullSizePhoto, .adjustmentData])
    }

    @Test("The RAW of a pair follows RAW alongside JPEG, and a ProRAW photo is the original")
    func raw() {
        #expect(rules().fileTypes(from: [.photo, .alternatePhoto]) == [.photo, .alternatePhoto])
        #expect(rules(off: [.rawWithJpeg]).fileTypes(from: [.photo, .alternatePhoto]) == [.photo])
        #expect(rules(off: [.rawWithJpeg]).fileTypes(from: [.photo]) == [.photo])
    }

    private static let editedAssets: [(available: Files, original: Files, edit: Files)] = [
        (editedPhoto, [.photo], [.fullSizePhoto, .adjustmentData]),
        (editedVideo, [.video], [.fullSizeVideo, .adjustmentData]),
        (editedLivePhoto, livePhoto, [.fullSizePhoto, .fullSizePairedVideo, .adjustmentData]),
    ]

    @Test("Edits decides between an edited asset's original, its edit and both", arguments: editedAssets)
    func edits(available: Files, original: Files, edit: Files) {
        #expect(rules(edits: .both).fileTypes(from: available) == original.union(edit))
        #expect(rules(edits: .edit).fileTypes(from: available) == edit)
        #expect(rules(edits: .original).fileTypes(from: available) == original)
    }

    @Test("Just the edit keeps each original that has no edited version")
    func justTheEditKeepsTheRest() {
        let rules = rules(edits: .edit)
        for unedited: Files in [[.photo], [.video], Self.livePhoto] { #expect(rules.fileTypes(from: unedited) == unedited) }
        #expect(rules.fileTypes(from: [.photo, .alternatePhoto, .fullSizePhoto]) == [.alternatePhoto, .fullSizePhoto])
        #expect(rules.fileTypes(from: [.photo, .pairedVideo, .fullSizePhoto]) == [.pairedVideo, .fullSizePhoto])
        #expect(rules.fileTypes(from: [.video, .adjustmentData]) == [.video, .adjustmentData])
    }

    @Test("The library is listed newest first, with hidden photos and every burst frame only when their settings are on")
    func fetchOptions() {
        for (off, hidden, bursts) in [([], true, true), ([.hiddenPhotos], false, true), ([.allBurstFrames], true, false)] as [([SettingKey], Bool, Bool)] {
            let options = DevicePhotoLibrary.options(for: BackupSettings(off: off))
            #expect(options.includeHiddenAssets == hidden)
            #expect(options.includeAllBurstAssets == bursts)
            #expect(options.sortDescriptors == [NSSortDescriptor(key: "creationDate", ascending: false)])
        }
    }

    @Test("Hidden photos and extra burst frames are left out until the settings are known")
    func fetchOptionsWithoutSettings() {
        let options = DevicePhotoLibrary.options(for: nil)
        #expect(!options.includeHiddenAssets)
        #expect(!options.includeAllBurstAssets)
    }

    private func rules(off: [SettingKey] = [], edits: BackupSettings.Edits = .both) -> BackupRules {
        BackupRules(settings: BackupSettings(off: off, edits: edits))
    }
}

private extension LibraryPhoto {
    init(_ mediaType: PHAssetMediaType, _ mediaSubtypes: PHAssetMediaSubtype = []) {
        self.init(localId: "", mediaType: mediaType, mediaSubtypes: mediaSubtypes, takenAt: nil, modifiedAt: nil)
    }
}

extension BackupSettings {
    init(off: [SettingKey], edits: Edits = .both, maxFileSize: Int = 1 << 40) {
        func setting(_ key: SettingKey, _ type: Setting.Kind, _ value: SettingValue) -> Setting {
            Setting(key: key, type: type, name: "", description: nil, info: nil, disabledWhen: nil, min: nil, max: nil, step: nil, unit: nil, options: nil, value: value)
        }
        let settings = off.map { setting($0, .boolean, .bool(false)) } + [
            setting(.edits, .dropdown, .text(edits.rawValue)), setting(.maxFileSizeBytes, .number, .number(maxFileSize)),
        ]
        self.init(sections: [.init(id: "uploads", name: "", icon: "", description: "", adminOnly: false, settings: settings)])
    }
}
