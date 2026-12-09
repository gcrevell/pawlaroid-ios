import SwiftUI

struct SetupView: View {
    private static let linkProblemID = "link-problem"

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @FocusState private var usernameFocused: Bool
    @FocusState private var passwordFocused: Bool
    @FocusState private var deviceNameFocused: Bool
    @FocusState private var codeFocused: Bool
    private let deviceName = DeviceModel.defaultName

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Hero(subtitle: "Connect this \(deviceName) to your Pawlaroid server to back up its photos.")
                if let problem = model.linkProblem {
                    Callout(.error, title: problem.title, message: problem.message, systemImage: "link")
                        .padding(.init(top: 0, leading: 16, bottom: 12, trailing: 16))
                        .id(Self.linkProblemID)
                }
                VStack(spacing: 12) {
                    if let link = model.pairingLink {
                        PairingDetailsCards(link: link)
                    } else {
                        ServerCard()
                        AccountCard(
                            usernameFocused: $usernameFocused, passwordFocused: $passwordFocused,
                            deviceNameFocused: $deviceNameFocused, codeFocused: $codeFocused
                        )
                    }
                    DeviceCard(defaultName: deviceName, isFocused: $deviceNameFocused)
                }
                .padding(.horizontal, 16)
                if model.step == .server && model.pairingLink == nil {
                    Callout(.tip, message: "Have Pawlaroid's Devices page open? Point the Camera app at its QR code and Pawlaroid fills all of this in.", announces: false)
                        .padding(.top, 18)
                        .padding(.horizontal, 32)
                }
            }
            .padding(.bottom, hidesPinnedButton ? 30 : 0)
            .stepCardAnimation(value: model.step.rawValue)
            .readableColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($scrollPosition)
        .onChange(of: model.linkProblem) {
            guard model.linkProblem != nil else { return }
            withAnimation(reduceMotion ? nil : .smooth) { scrollPosition.scrollTo(id: Self.linkProblemID) }
        }
        .onChange(of: model.serverProblem) {
            guard model.serverProblem != nil else { return }
            withAnimation(reduceMotion ? nil : .smooth) { scrollPosition.scrollTo(id: ServerCard.problemID) }
        }
        .onChange(of: model.signInProblem) {
            guard model.signInProblem != nil else { return }
            withAnimation(reduceMotion ? nil : .smooth) { scrollPosition.scrollTo(id: AccountCard.problemID) }
        }
        .onChange(of: model.pairingCodeProblemCount) {
            withAnimation(reduceMotion ? nil : .smooth) { scrollPosition.scrollTo(id: AccountCard.codeProblemID) }
        }
        .safeAreaInset(edge: .bottom) {
            if !hidesPinnedButton {
                VStack(spacing: 6) {
                    Button { Task { await pinnedAction() } } label: {
                        buttonLabel.font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.extraLarge)
                    .tint(.accentDeep)
                    .disabled(!canUsePinnedButton)
                    if isLink {
                        Button(action: model.cancelPairing) {
                            Text("Cancel").font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 22)
                .padding(.bottom, 10)
                .readableColumn()
                .background(LinearGradient(stops: [.init(color: Color.surfacePage.opacity(0), location: 0), .init(color: Color.surfacePage, location: 0.3)], startPoint: .top, endPoint: .bottom))
            }
        }
        .background(Color.surfacePage)
    }

    private var hidesPinnedButton: Bool {
        model.step == .account && model.signInMethod == .qrCode && !model.isTypingCode
    }

    private var isLink: Bool {
        model.pairingLink != nil
    }

    private var isPairing: Bool {
        isLink || model.step == .account && model.isTypingCode
    }

    private var submits: Bool {
        isLink || model.step == .account
    }

    private var canUsePinnedButton: Bool {
        submits ? model.canSubmit : model.canCheck
    }

    private func pinnedAction() async {
        if submits { await model.submit() } else { await model.checkServer() }
    }

    private var buttonLabel: some View {
        let isSignIn = submits
        let title = isPairing ? "Pair" : isSignIn ? "Sign in" : model.step == .noAccounts ? "Check again" : "Check server"
        let isBusy = isSignIn ? model.isSigningIn : model.isChecking
        return HStack(spacing: 8) {
            if model.step == .noAccounts { Image(systemName: "arrow.clockwise").accessibilityHidden(true) }
            Text(title)
        }
        .opacity(isBusy ? 0 : 1)
        .overlay { if isBusy { ProgressView() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(isBusy ? (isPairing ? "Pairing" : isSignIn ? "Signing in" : "Checking") : "")
    }
}

struct Hero: View {
    let subtitle: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pawlaroid").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PawlaroidMark(size: 52)
        }
        .padding(.init(top: 12, leading: 20, bottom: 18, trailing: 20))
    }
}

struct PawlaroidMark: View {
    let size: Double

    var body: some View {
        Image(systemName: "pawprint.fill")
            .font(.system(size: size * 6 / 13))
            .foregroundStyle(Color.accentColor)
            .frame(width: size, height: size)
            .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: size * 15 / 52))
            .accessibilityHidden(true)
    }
}

extension View {
    func readableColumn() -> some View {
        frame(maxWidth: 552).frame(maxWidth: .infinity)
    }
}

#Preview {
    SetupView().environment(AppModel(sessionStore: KeychainSessionStore()))
}
