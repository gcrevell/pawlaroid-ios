import SwiftUI

struct SignedInRoot: View {
    let session: SavedSession
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings: SettingsModel?
    @State private var photoAccess = PhotoAccess()

    init(session: SavedSession) {
        self.session = session
        _settings = State(initialValue: URL(string: session.origin).map { SettingsModel(api: APIClient(origin: $0, token: session.token)) })
    }

    var body: some View {
        NavigationStack {
            UploadsView(session: session, photoAccess: photoAccess)
        }
        .environment(settings)
        .background {
            Color.clear
                .alert(
                    "Pair with \(model.replacingLink?.server.origin.withoutScheme ?? "") instead?",
                    isPresented: .init(get: { model.replacingLink != nil }, set: { _ in }), presenting: model.replacingLink
                ) { link in
                    Button("Pair") { Task { await model.replaceServer(link) } }
                    Button("Cancel", role: .cancel) { model.keepServer() }
                } message: { _ in
                    Text("Pawlaroid backs up to one server at a time, so pairing signs this \(DeviceModel.defaultName) out of \(session.origin.withoutScheme).")
                }
                .id(model.replacingLink.map { $0.server.origin + $0.code.value })
        }
        .alert(
            model.linkProblem?.title ?? "", isPresented: .init(get: { model.linkProblem != nil }, set: { if !$0 { model.dismissLinkProblem() } }),
            presenting: model.linkProblem
        ) { _ in
            Button("OK") {}
        } message: {
            Text($0.message)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.checkSession() }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await settings?.load() }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.backup?.watchServer() }
        }
        .onChange(of: scenePhase == .active && photoAccess.canSeePhotos, initial: true) { _, canBackUp in
            if canBackUp { model.startBackup() }
        }
        .task(id: model.backup?.problem) {
            if model.backup?.problem == .signedOut { await model.checkSession() }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { finishSaving() }
        }
    }

    private func finishSaving() {
        guard let save = settings?.endPauses() else { return }
        var background = UIBackgroundTaskIdentifier.invalid
        func end() {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask(expirationHandler: end)
        Task {
            await save.value
            end()
        }
    }
}
