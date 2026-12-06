import SwiftUI

private let pageBackground = Color(light: 0xF2F2F4, dark: 0x1C1C1F)

struct SetupView: View {
    @State private var address = ""
    private let deviceName = DeviceModel.defaultName

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                VStack(spacing: 12) {
                    ServerCard(address: $address)
                    AccountCard()
                    DeviceCard(deviceName: deviceName)
                }
                .padding(.horizontal, 16)
                Callout(.tip, message: "Have Pupload's Devices page open? Point the Camera app at its QR code and Pupload fills all of this in.", announces: false)
                    .padding(.top, 18)
                    .padding(.horizontal, 32)
            }
            .readableColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button { } label: {
                Text("Check server").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .tint(.accentDeep)
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 10)
            .readableColumn()
            .background(LinearGradient(stops: [.init(color: pageBackground.opacity(0), location: 0), .init(color: pageBackground, location: 0.3)], startPoint: .top, endPoint: .bottom))
        }
        .background(pageBackground)
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pupload").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Connect this \(deviceName) to your Pupload server to back up its photos.")
                    .font(.subheadline).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "pawprint.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.accentColor)
                .frame(width: 52, height: 52)
                .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 15))
                .accessibilityHidden(true)
        }
        .padding(.init(top: 12, leading: 20, bottom: 18, trailing: 20))
    }
}

private extension View {
    func readableColumn() -> some View {
        frame(maxWidth: 520).frame(maxWidth: .infinity)
    }
}

#Preview {
    SetupView()
}
