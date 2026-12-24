import SatelliteNebula
import SwiftUI

struct PhotoPathSetting: View {
    let setting: Setting
    @Binding var isEditing: Bool

    var body: some View {
        Button { isEditing = true } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    SettingLabel(setting: setting)
                    Text(setting.shownValue)
                        .typesettingLanguage(unhyphenated)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(SettingText(color: .textSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.bold()).foregroundStyle(Color.borderMuted)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.setting)
        .sheet(isPresented: $isEditing) { PhotoPathSheet(setting: setting).environment(\.isEnabled, true) }
    }
}

private struct PhotoPathSheet: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editor: PhotoPathEditor
    @State private var save: Task<Void, Never>?
    @State private var refusal: APIError?
    @State private var shownProblem: String?
    @FocusState private var isFocused: Bool

    init(setting: Setting) {
        self.setting = setting
        _editor = State(initialValue: PhotoPathEditor(setting.value.text ?? ""))
    }

    private var path: PhotoPath { editor.path }
    private var isChanged: Bool { editor.isChanged(from: setting.value.text) }
    private var problem: String? { isChanged ? path.problem : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.isReachable {
                        LostServerCallout(message: "You can save this once this \(DeviceModel.defaultName) connects to it again.", announces: model.saveProblems.values.contains(where: \.isLostServer))
                    }
                    if let description = setting.description {
                        Text(description).font(.subheadline).foregroundStyle(Color.textSecondary).padding(.horizontal, 4)
                    }
                    field
                    if let shownProblem {
                        Label(shownProblem, systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(Color.stateError).padding(.horizontal, 4)
                    }
                    if let refusal { Callout(.error, title: "Couldn't save \(setting.name)", message: refusal.message) }
                    variables
                    example
                    if shownProblem == nil, let warning = path.warning { Callout(.warning, message: warning, announces: false) }
                    Text("A new path applies to new photos only. Photos already on the server aren't moved.")
                        .font(.footnote).foregroundStyle(Color.textMuted).padding(.horizontal, 4)
                }
                .disabled(save != nil)
                .padding(16)
                .readableColumn()
            }
            .scrollBounceBehavior(.basedOnSize)
            .containerBackground(Color.surfacePage, for: .navigation)
            .navigationTitle(setting.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar { buttons }
        }
        .interactiveDismissDisabled(save != nil)
        .onAppear { isFocused = true }
        .onChange(of: path) {
            refusal = nil
            if shownProblem != problem { shownProblem = nil }
        }
        .task(id: path) { await showProblemAfterPause() }
        .onChange(of: shownProblem) {
            if let shownProblem { AccessibilityNotification.Announcement(shownProblem).post() }
        }
        .task(id: save) { await finishSaving() }
    }

    private var field: some View {
        FormField(setting.name, isFocused: $isFocused, hasError: shownProblem != nil) {
            PhotoPathField(editor: editor)
        }
    }

    private var variables: some View {
        FlowLayout(spacing: 8) {
            ForEach(PhotoPath.variables, id: \.value) { variable in
                Button {
                    editor.add(variable)
                    isFocused = true
                } label: {
                    Text(variable.value)
                        .padding(.horizontal, 13).frame(minHeight: 36)
                        .background(Color.accentPrimary.tint, in: .capsule)
                        .contentShape(.rect.inset(by: -4))
                }
                .accessibilityLabel("Add \(variable.name)")
            }
        }
        .font(.subheadline.monospaced().weight(.semibold))
        .foregroundStyle(Color.accentPrimary)
        .buttonStyle(.plain)
    }

    private var example: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Example").font(.footnote.weight(.semibold)).foregroundStyle(Color.textMuted)
            Text(path.example).typesettingLanguage(unhyphenated).font(.callout.monospaced())
        }
        .padding(.init(top: 12, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfacePanel, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: "xmark", role: .cancel) {
                save = nil
                dismiss()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if save == nil {
                Button("Save", systemImage: "checkmark", role: .confirm) {
                    refusal = nil
                    save = model.change(setting.key, to: .text(path.text))
                }
                .tint(.accentPrimaryDeep)
                .disabled(!isChanged || problem != nil || !model.isReachable)
            } else {
                ProgressView().accessibilityLabel("Saving")
            }
        }
    }

    // A path is wrong for a moment after every / and { typed, so the problem waits for a pause.
    private func showProblemAfterPause() async {
        guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
        shownProblem = problem
    }

    private func finishSaving() async {
        guard let save else { return }
        await save.value
        guard !Task.isCancelled else { return }
        self.save = nil
        guard let problem = model.takeSaveProblem(for: setting.key) else { return dismiss() }
        if !problem.isLostServer { refusal = problem }
    }
}
