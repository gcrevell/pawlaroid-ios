import Observation
import Photos

@MainActor @Observable
final class PhotoAccess {
    enum Problem {
        case limited, off, restricted

        var title: String {
            switch self {
            case .limited: "Only some photos are backed up"
            case .off: "Photo access is off"
            case .restricted: "Photo access is restricted"
            }
        }

        var message: String {
            switch self {
            case .limited: "Pawlaroid can only see some of your photos. To back up all of them, turn on Full Access in Settings."
            case .off: "Pawlaroid can't back up anything until it can see your photos. In Settings, tap Photos, then Full Access."
            case .restricted: "Pawlaroid can't back up anything, and access can't be turned on here. Screen Time or a device management profile may be blocking it."
            }
        }
    }

    private(set) var status: PHAuthorizationStatus
    private var isAsking = false
    private let readStatus: () -> PHAuthorizationStatus
    private let ask: () async -> PHAuthorizationStatus

    init(
        readStatus: @escaping () -> PHAuthorizationStatus = { PHPhotoLibrary.authorizationStatus(for: .readWrite) },
        ask: @escaping () async -> PHAuthorizationStatus = { await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
    ) {
        self.readStatus = readStatus
        self.ask = ask
        status = readStatus()
    }

    var canSeePhotos: Bool { status == .authorized || status == .limited }

    var problem: Problem? {
        switch status {
        case .limited: .limited
        case .denied: .off
        case .restricted: .restricted
        default: nil
        }
    }

    func update() async {
        status = readStatus()
        guard status == .notDetermined, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        status = await ask()
    }
}
