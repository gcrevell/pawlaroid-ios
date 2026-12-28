import Foundation
import Testing
@testable import Pawlaroid

@MainActor
struct StatusTextTests {
    @Test("Each state says how many photos are waiting or failed, and one photo is a photo", arguments: [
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

    @Test("A backup that finished less than a minute ago was just now, even if the clock was set back since")
    func justNow() {
        let now = Date.now
        #expect([-3600, 0, 59].map { BackupStatus.text(for: now - $0, now: now) } == ["Just now", "Just now", "Just now"])
        #expect(BackupStatus.text(for: now - 3600, now: now) != "Just now")
    }
}
