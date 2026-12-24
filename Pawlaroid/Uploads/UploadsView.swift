import PhotosUI
import SatelliteNebula
import SwiftUI

struct UploadsView: View {
    let session: SavedSession
    @Environment(AppModel.self) private var model
    @Environment(SettingsModel.self) private var settings: SettingsModel?
    @Environment(\.scenePhase) private var scenePhase
    @State private var photoAccess = PhotoAccess()
    @State private var pickerPresenter = UIViewController()
    @State private var photos: GridPhotos?

    var body: some View {
        ZStack {
            if let photos, !photos.sections.isEmpty {
                PhotoGrid(photos: photos) { photoAccessCard }.ignoresSafeArea()
            } else {
                ScrollView { photoAccessCard }
            }
        }
        .background(PickerPresenter(controller: pickerPresenter))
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
            let loaded = await GridPhotos.load(for: settings?.settings)
            if !Task.isCancelled { photos = loaded }
        }
    }

    private var photosToShow: [Bool] {
        [photoAccess.canSeePhotos, settings?.settings?.hiddenPhotos ?? false, settings?.settings?.allBurstFrames ?? false]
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
        UploadsView(session: SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone"))
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}
