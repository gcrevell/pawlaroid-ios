import SwiftUI

struct SignedInRoot: View {
    let session: SavedSession
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            UploadsView(session: session)
        }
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
    }
}
