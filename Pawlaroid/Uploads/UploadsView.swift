import PhotosUI
import SatelliteNebula
import SwiftUI

struct UploadsView: View {
    private struct PhotosToShow: Equatable {
        let access: PHAuthorizationStatus
        let hiddenPhotos, allBurstFrames: Bool
        let today: Date
    }

    private struct PhotosToCount: Equatable {
        let photos: UUID?
        let settings: BackupSettings?
    }

    let session: SavedSession
    let photoAccess: PhotoAccess
    @Environment(AppModel.self) private var model
    @Environment(SettingsModel.self) private var settings: SettingsModel?
    @Environment(\.backupStore) private var store
    @Environment(UploadProgress.self) private var progress: UploadProgress?
    @Environment(\.scenePhase) private var scenePhase
    @State private var pickerPresenter = UIViewController()
    @State private var photos: GridPhotos?
    @State private var statuses = PhotoStatuses()
    @State private var shownStatus = ShownStatus()
    @State private var today = Calendar.current.startOfDay(for: .now)

    var body: some View {
        ZStack {
            if let photos {
                PhotoGrid(photos: photos, statuses: statuses) {
                    VStack(spacing: 0) {
                        photoAccessCard
                        if photos.sections.isEmpty {
                            ContentUnavailableView(
                                "Nothing to back up yet", systemImage: "photo.on.rectangle.angled", description: Text("Your photos and videos will show up here."))
                        } else {
                            StatusCard(shown: shownStatus, backup: model.backup, tryAgain: model.startBackup)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .readableColumn()
                        }
                    }
                }
                .ignoresSafeArea()
            } else {
                ScrollView { photoAccessCard }
            }
        }
        .background(PickerPresenter(controller: pickerPresenter))
        .background(StatusAnnouncer(shown: shownStatus, backup: model.backup))
        .background(Color.surfacePage)
        .navigationTitle("Uploads")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbarBackground(Color.surfacePage, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .toolbar {
            NavigationLink {
                SettingsView(session: session, connection: model.connection, serverVersion: model.serverVersion)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await photoAccess.update() }
        }
        .task(id: photosToShow) {
            guard photoAccess.canSeePhotos else { return photos = nil }
            await GridPhotos.follow(for: settings?.settings) { if !Task.isCancelled { photos = $0 } }
        }
        .onChange(of: photos?.id) { old, _ in
            if old != nil, scenePhase == .active { model.libraryChanged() }
        }
        .task(id: settings?.settings) {
            if let store, let progress { await statuses.follow(PhotoStatusLookup(store: store), settings: settings?.settings, progress: progress) }
        }
        .task(id: PhotosToCount(photos: photos?.id, settings: settings?.settings)) {
            guard let store, let photos else { return shownStatus.status = nil }
            await BackupStatus.follow(photos.photos, settings: settings?.settings, store: store) { if !Task.isCancelled { shownStatus.status = $0 } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    private var photosToShow: PhotosToShow {
        let settings = settings?.settings
        return PhotosToShow(
            access: photoAccess.status, hiddenPhotos: settings?.hiddenPhotos ?? false, allBurstFrames: settings?.allBurstFrames ?? false, today: today)
    }

    private var photoAccessCard: some View {
        VStack(spacing: 0) {
            if let problem = photoAccess.problem {
                PhotoAccessCard(problem: problem) { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: pickerPresenter) }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
        .readableColumn()
    }
}

private struct PickerPresenter: UIViewControllerRepresentable {
    let controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

#Preview {
    NavigationStack {
        UploadsView(session: SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone"), photoAccess: PhotoAccess())
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}
