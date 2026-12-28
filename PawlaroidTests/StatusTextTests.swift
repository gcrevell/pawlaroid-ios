import Foundation
import Testing
@testable import Pawlaroid

@MainActor
struct StatusTextTests {
    @Test("Each state says how many photos are waiting or failed, and one photo is a photo", arguments: [
        ([.queued: 13], .waiting, "13 photos are queued. They upload while this DEVICE charges, or when you tap Back up now."),
        ([.queued: 1], .waiting, "1 photo is queued. It uploads while this DEVICE charges, or when you tap Back up now."),
        ([.queued: 10, .uploading: 3], .notReachable, "13 photos are queued. They upload when this DEVICE can reach it again."),
        ([.queued: 1], .notReachable, "1 photo is queued. It uploads when this DEVICE can reach it again."),
        ([.failed: 3, .queued: 10], .outOfSpace, "3 photos couldn't upload and 10 are queued. Free up space on the server, then try again."),
        ([.failed: 1, .queued: 1], .outOfSpace, "1 photo couldn't upload and 1 is queued. Free up space on the server, then try again."),
        ([.queued: 1], .outOfSpace, "1 photo is queued. Free up space on the server, then try again."),
        ([.failed: 2], .outOfSpace, "2 photos couldn't upload. Free up space on the server, then try again."),
        ([.uploaded: 5], .outOfSpace, "Free up space on the server, then try again."),
        ([.uploaded: 5, .failed: 1], .backedUp, "1 photo couldn't upload."),
        ([.uploaded: 5], .backedUp, nil), ([.queued: 5, .failed: 1], .backingUp, nil),
    ] as [([PhotoStatus: Int], BackupStatus.State, String?)])
    func messages(counts: [PhotoStatus: Int], state: BackupStatus.State, expected: String?) {
        #expect(BackupStatus(counts: counts, finishedAt: nil).message(for: state) == expected?.replacing("DEVICE", with: DeviceModel.defaultName))
    }

    @Test("The progress leaves out skipped photos, and is empty when all of them are")
    func progress() {
        #expect(BackupStatus(counts: [.uploaded: 1, .queued: 2, .failed: 1, .skipped: 6], finishedAt: nil).progress == 0.25)
        #expect(BackupStatus(counts: [.skipped: 6], finishedAt: nil).progress == 0)
    }

    @Test("A backup that finished less than a minute ago was just now, even if the clock was set back since", arguments: [
        (-3600, "Just now"), (0, "Just now"), (59, "Just now"), (60, "1 minute ago"), (3 * 3600, "3 hours ago"), (24 * 3600, "Yesterday"),
    ] as [(TimeInterval, String)])
    func dates(ago: TimeInterval, expected: String) {
        let now = Date(timeIntervalSince1970: 1_796_600_400)
        #expect(BackupStatus.text(for: now - ago, now: now) == expected)
    }
}
