import Foundation

extension BackupStatus.State {
    var title: String {
        switch self {
        case .outOfSpace: "Your server is out of space"
        case .notReachable: "Can't reach your server"
        case .waiting: "Waiting to back up"
        case .backingUp: "Backing up"
        case .backedUp: "All backed up"
        }
    }
}

extension BackupStatus {
    var progress: Double { total == 0 ? 0 : Double(self[.uploaded]) / Double(total) }

    @MainActor func message(for state: State) -> String? {
        let waiting = self[.queued] + self[.uploading], failed = self[.failed]
        let promise = waiting == 1 ? "It uploads" : "They upload"
        switch state {
        case .backingUp: return nil
        case .backedUp: return failed == 0 ? nil : "\(Self.photos(failed)) couldn't upload."
        case .waiting: return "\(Self.photos(waiting)) \(Self.areQueued(waiting)). \(promise) while this \(DeviceModel.defaultName) charges, or when you tap Back up now."
        case .notReachable:
            return "\(Self.photos(waiting)) \(Self.areQueued(waiting)). \(promise) when this \(DeviceModel.defaultName) can reach it again."
        case .outOfSpace:
            let stuck = switch (failed, waiting) {
            case (0, 0): ""
            case (0, _): "\(Self.photos(waiting)) \(Self.areQueued(waiting)). "
            case (_, 0): "\(Self.photos(failed)) couldn't upload. "
            default: "\(Self.photos(failed)) couldn't upload and \(waiting.formatted()) \(Self.areQueued(waiting)). "
            }
            return stuck + "Free up space on the server, then try again."
        }
    }

    static func text(for date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        return Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .named, capitalizationContext: .beginningOfSentence).format(now)
    }

    private static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count.formatted()) photos" }

    private static func areQueued(_ count: Int) -> String { count == 1 ? "is queued" : "are queued" }
}
