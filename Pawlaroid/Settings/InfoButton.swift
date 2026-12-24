import SatelliteNebula
import SwiftUI

/// Where a setting's label leaves room for its info button, which sits outside the control so it works while the setting is locked.
struct InfoPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct InfoButton: View {
    let name: String
    let info: String
    @State private var isOpen = false

    static var symbol: some View { Image(systemName: "info.circle") }

    var body: some View {
        Button { isOpen = true } label: {
            Self.symbol.foregroundStyle(Color.accentPrimary).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(name)")
        .sheet(isPresented: $isOpen) { InfoSheet(name: name, info: info) }
    }
}

private struct InfoSheet: View {
    let name: String
    let info: String
    @Environment(\.dismiss) private var dismiss
    @State private var height = 200.0

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(info)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.init(top: 8, leading: 24, bottom: 20, trailing: 24))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Double.self) { $0.contentSize.height + $0.contentInsets.top } action: { height = $1 }
            .containerBackground(Color.surfacePage, for: .navigation)
            .navigationTitle(name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
        }
        .frame(idealHeight: height)
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        .presentationDetents([.height(height)])
    }
}
