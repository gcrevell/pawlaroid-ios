import SatelliteNebula
import SwiftUI

struct BackupSettingsView: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if model.settings != nil {
                    ForEach(model.sections, id: \.id) { card($0) }
                } else if let problem = model.loadProblem {
                    Callout(.error, title: "Couldn't load the settings", message: problem.message)
                    Button("Try again", systemImage: "arrow.clockwise") { Task { await model.load() } }
                        .buttonStyle(.grayCapsule)
                } else {
                    ProgressView("Loading settings").padding(.top, 48)
                }
            }
            .padding(16)
            .readableColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.surfacePage)
        .navigationTitle("Backup settings")
        .toolbarTitleDisplayMode(.large)
        .onDisappear { model.forgetSaveProblems() }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.load() }
        }
        .task(id: model.isReachable) {
            while model.settings != nil, !model.isReachable, (try? await Task.sleep(for: .seconds(5))) != nil {
                await model.load()
            }
        }
    }

    private func card(_ section: BackupSettings.Section) -> some View {
        Card(section.name, subtitle: section.description, systemImage: section.systemImage, tint: section.tint) {
            VStack(spacing: 0) {
                ForEach(section.settings, id: \.key) { setting in
                    if setting.key != section.settings.first?.key { Color.borderDefault.frame(height: 0.5) }
                    SettingView(setting: setting)
                }
            }
            .padding(.top, -4)
            .padding(.bottom, -12)
        }
    }
}

private extension BackupSettings.Section {
    var systemImage: String {
        switch icon {
        case "folder": "folder"
        case "upload": "tray.and.arrow.up"
        case "refresh": "arrow.trianglehead.2.clockwise.rotate.90"
        default: "gearshape"
        }
    }

    var tint: Color {
        switch id {
        case "files": .syntaxCyan
        case "uploads": .accentColor
        case "sync": .syntaxTeal
        default: .syntaxPeriwinkle
        }
    }
}
