import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable {
        case setup, signedIn(SavedSession), confirmPairing(CheckedServer, SignInAnswer)
    }

    enum Connection: Equatable {
        case connected(version: String), notReachable
    }

    enum Step: Int {
        case server = 1, noAccounts, account
    }

    enum SignInMethod {
        case password, qrCode
    }

    struct CheckedServer: Equatable {
        let address: ServerAddress
        let info: ServerInfo

        var shownAddress: String {
            address.origin.withoutScheme
        }
    }

    struct AddressHelp: Equatable {
        var origin: String?
        var isLocal = false

        var lead: String {
            guard origin != nil else { return "The address you open Pawlaroid at in a browser." }
            return isLocal ? "A local address, so Pawlaroid will use " : "Pawlaroid will use "
        }

        var text: String { lead + (origin ?? "") }
    }

    enum ServerProblem: Equatable {
        case refused(ServerAddress.Refusal)
        case unreachable(isLocal: Bool)
        case notPawlaroid

        private static let addressOnly = "Pawlaroid needs only the server's address, like pi.local:7875 or pawlaroid.example.com."

        var title: String {
            switch self {
            case .refused(.plainHTTPNotLocal(let host)): "Use https for \(host)"
            case .refused(.path): "Leave out the path"
            case .refused(.query): "Leave out the query"
            case .refused(.fragment): "Leave out the #"
            case .refused(.userInfo): "Leave out the username"
            case .refused(.unsupportedScheme): "Use http or https"
            case .refused(.invalid), .refused(.empty): "Check the address"
            case .unreachable: "Couldn't reach the server"
            case .notPawlaroid: "Not a Pawlaroid server"
            }
        }

        var message: String {
            switch self {
            case .refused(.plainHTTPNotLocal):
                "Plain http only works for a local address, like 192.168.1.20 or pi.local. Use your Pi's IP address instead, or set up https."
            case .refused(.path): "\(Self.addressOnly) Delete the path, like /devices, and anything after it."
            case .refused(.query): "\(Self.addressOnly) Delete the ? and anything after it."
            case .refused(.fragment): "\(Self.addressOnly) Delete the # and anything after it."
            case .refused(.userInfo): "\(Self.addressOnly) Delete the name and @, and sign in on the next step."
            case .refused(.unsupportedScheme):
                "Start the address with https://, or http:// for a local address, or leave that part out, like pi.local:7875."
            case .refused(.invalid), .refused(.empty):
                "This doesn't look like a server address. Type one like pi.local:7875, 192.168.1.20:7875 or pawlaroid.example.com."
            case .unreachable(isLocal: false):
                "Check the address and your connection, then try again."
            case .unreachable(isLocal: true):
                "Check the address and your connection, and that Local Network is on for Pawlaroid in Settings. Then try again."
            case .notPawlaroid:
                "This address doesn't answer like a Pawlaroid server. Check the address and its port, then try again."
            }
        }

        init?(_ error: any Error, at server: ServerAddress) {
            switch error {
            case is CancellationError: return nil
            case APIError.unreachable: self = .unreachable(isLocal: server.isLocal)
            default: self = .notPawlaroid
            }
        }

        var systemImage: String? {
            switch self {
            case .refused(.plainHTTPNotLocal): "lock.open"
            case .unreachable: "wifi.exclamationmark"
            default: nil
            }
        }
    }

    var phase: Phase {
        didSet {
            guard phase != oldValue else { return }
            saveFailed = false
            linkProblem = nil
            forgetPhoto()
            replacingLink = nil
            if phase != .setup { pairingLink = nil }
        }
    }
    var address = "" {
        didSet {
            guard address != oldValue else { return }
            serverProblem = nil
            linkProblem = nil
        }
    }
    private var checkAttempt: UUID?
    var isChecking: Bool { checkAttempt != nil }
    private(set) var checkedServer: CheckedServer? {
        didSet {
            guard checkedServer != oldValue else { return }
            signInAttempt = nil
            signInProblem = nil
            signInMethod = .password
        }
    }
    private(set) var serverProblem: ServerProblem?
    private(set) var pairingLink: PairLink?
    private(set) var replacingLink: PairLink?
    private(set) var linkProblem: PairLink.Refusal?
    private(set) var unreadablePhoto: Data?
    private(set) var unreadablePhotoCount = 0
    private var photoAttempt: UUID?
    private(set) var connection: Connection? {
        didSet {
            switch connection {
            case .connected(let version): serverVersion = version
            case .notReachable: break
            case nil: serverVersion = nil
            }
        }
    }
    private(set) var serverVersion: String?
    private(set) var saveFailed = false
    var username = ""
    var password = ""
    var deviceName = DeviceModel.defaultName
    var signInMethod = SignInMethod.password {
        didSet {
            guard signInMethod == .password else { return }
            stopTypingCode()
            forgetPhoto()
        }
    }
    var pairingCode = "" {
        didSet { if pairingCode != oldValue { pairingCodeProblem = nil } }
    }
    private(set) var isTypingCode = false
    private(set) var pairingCodeProblem: String?
    private(set) var pairingCodeProblemCount = 0
    private var signInAttempt: UUID?
    var isSigningIn: Bool { signInAttempt != nil }
    private(set) var signInProblem: APIError?

    let sessionStore: any SessionStore
    let backup: Backup?
    private let makeClient: @Sendable (_ origin: URL, _ token: String?) -> any ServerAPI
    private let installID: @Sendable () throws -> String
    private let readPairLink: @Sendable (Data) async throws(PairLink.Refusal) -> PairLink?

    init(
        sessionStore: any SessionStore, backup: Backup? = nil,
        makeClient: @escaping @Sendable (_ origin: URL, _ token: String?) -> any ServerAPI = { APIClient(origin: $0, token: $1) },
        installID: @escaping @Sendable () throws -> String = { try InstallID().read() },
        readPairLink: @escaping @Sendable (Data) async throws(PairLink.Refusal) -> PairLink? = { try await QRCodeReader().pairLink(in: $0) }
    ) {
        self.sessionStore = sessionStore
        self.backup = backup
        self.makeClient = makeClient
        self.installID = installID
        self.readPairLink = readPairLink
        let saved = Result { try sessionStore.read() }
        phase = (try? saved.get()).map(Phase.signedIn) ?? .setup
        // The app can be closed before it has deleted everything.
        if case .success(nil) = saved { backup?.signOut() }
    }

    var step: Step {
        guard let checkedServer else { return .server }
        return checkedServer.info.setupNeeded ? .noAccounts : .account
    }

    var canCheck: Bool {
        step != .account && !isChecking && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canSignIn: Bool {
        step == .account && signInMethod == .password && !isSigningIn && !trimmedDeviceName.isEmpty
    }

    var canPair: Bool {
        guard !isSigningIn, !trimmedDeviceName.isEmpty else { return false }
        return pairingLink != nil || step == .account && isTypingCode && !trimmedPairingCode.isEmpty
    }

    var canSubmit: Bool { pairingLink != nil || isTypingCode ? canPair : canSignIn }

    private var trimmedPairingCode: String {
        pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDeviceName: String {
        deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var addressHelp: AddressHelp {
        guard let server = try? ServerAddress(address) else { return AddressHelp() }
        return AddressHelp(origin: server.origin, isLocal: server.origin.hasPrefix("http://"))
    }

    func checkServer() async {
        guard !isChecking else { return }
        let before = checkedServer
        serverProblem = nil
        linkProblem = nil
        let typed = address
        let server: ServerAddress
        do throws(ServerAddress.Refusal) {
            server = try ServerAddress(typed)
        } catch {
            if error != .empty { serverProblem = .refused(error) }
            return
        }
        guard let origin = URL(string: server.origin) else {
            preconditionFailure("ServerAddress made the origin \(server.origin), which isn't a URL. Fix ServerAddress to refuse it.")
        }
        let attempt = UUID()
        checkAttempt = attempt
        defer { if checkAttempt == attempt { checkAttempt = nil } }
        let info: ServerInfo
        do {
            info = try await makeClient(origin, nil).info()
        } catch {
            guard checkAttempt == attempt, typed == address, checkedServer == before,
                let problem = ServerProblem(error, at: server) else { return }
            serverProblem = problem
            checkedServer = nil
            return
        }
        guard checkAttempt == attempt, typed == address, checkedServer == before else { return }
        checkedServer = CheckedServer(address: server, info: info)
    }

    func change() {
        checkedServer = nil
    }

    func open(_ url: URL) async {
        let link: PairLink
        do throws(PairLink.Refusal) {
            guard let opened = try PairLink(url) else { return }
            link = opened
        } catch {
            switch phase {
            case .setup: showLinkProblem(error)
            case .signedIn:
                replacingLink = nil
                linkProblem = error
            case .confirmPairing: return
            }
            return
        }
        let unsaved: (any ServerAPI)?
        switch phase {
        case .signedIn:
            linkProblem = nil
            replacingLink = link
            return
        case .setup: unsaved = nil
        case .confirmPairing(let server, let answer): unsaved = unsavedClient(server, answer)
        }
        showPairingDetails(link)
        phase = .setup
        try? await unsaved?.signOut()
    }

    func readPhoto(_ data: Data) async {
        guard phase == .setup else { return }
        let attempt = UUID()
        photoAttempt = attempt
        let link: PairLink?
        do throws(PairLink.Refusal) {
            link = try await readPairLink(data)
        } catch {
            if photoAttempt == attempt { showLinkProblem(error) }
            return
        }
        guard photoAttempt == attempt else { return }
        if let link {
            showPairingDetails(link)
        } else {
            forgetPhoto()
            linkProblem = nil
            unreadablePhoto = data
            unreadablePhotoCount += 1
        }
    }

    private func showPairingDetails(_ link: PairLink) {
        address = ""
        password = ""
        checkAttempt = nil
        endPairingAttempt()
        checkedServer = nil
        forgetPhoto()
        linkProblem = nil
        pairingLink = link
    }

    private func showLinkProblem(_ problem: PairLink.Refusal) {
        if pairingLink != nil { endPairingAttempt() }
        pairingLink = nil
        forgetPhoto()
        linkProblem = problem
    }

    private func forgetPhoto() {
        photoAttempt = nil
        unreadablePhoto = nil
    }

    func cancelPairing() {
        endPairingAttempt()
        pairingLink = nil
    }

    private func endPairingAttempt() {
        signInAttempt = nil
        serverProblem = nil
        signInProblem = nil
    }

    func typeCode() {
        forgetPhoto()
        signInProblem = nil
        isTypingCode = true
    }

    private func stopTypingCode() {
        guard isTypingCode else { return }
        isTypingCode = false
        pairingCode = ""
        signInProblem = nil
    }

    func signIn() async {
        guard phase == .setup, canSignIn, let checked = checkedServer else { return }
        let signedIn = await signIn(to: checked.address, knownInfo: checked.info) {
            try await $0.signIn(username: username, password: password, device: $1)
        }
        if signedIn { password = "" } else if case .unauthorized = signInProblem { password = "" }
    }

    func submit() async {
        if pairingLink != nil || isTypingCode { await pair() } else { await signIn() }
    }

    func pair() async {
        guard phase == .setup, canPair else { return }
        signInProblem = nil
        if let link = pairingLink {
            serverProblem = nil
            await signIn(to: link.server, knownInfo: nil) { try await $0.signIn(pairingCode: link.code, device: $1) }
            return
        }
        guard let checked = checkedServer else { return }
        guard let code = PairingCode(pairingCode) else {
            pairingCodeProblem = "A pairing code has 12 letters and numbers"
            pairingCodeProblemCount += 1
            return
        }
        let paired = await signIn(to: checked.address, knownInfo: checked.info) {
            try await $0.signIn(pairingCode: code, device: $1)
        }
        if paired { pairingCode = "" }
    }

    @discardableResult
    private func signIn(
        to server: ServerAddress, knownInfo: ServerInfo?,
        sending request: (any ServerAPI, DeviceBody) async throws -> SignInAnswer
    ) async -> Bool {
        signInProblem = nil
        guard let origin = URL(string: server.origin) else {
            preconditionFailure("ServerAddress made the origin \(server.origin), which isn't a URL. Fix ServerAddress to refuse it.")
        }
        let device: DeviceBody
        do {
            device = DeviceBody(installId: try installID(), name: trimmedDeviceName, model: DeviceModel.identifier)
        } catch {
            return false
        }
        let attempt = UUID()
        signInAttempt = attempt
        let client = makeClient(origin, nil)
        let info: ServerInfo
        if let knownInfo {
            info = knownInfo
        } else {
            do {
                info = try await client.info()
            } catch {
                guard finish(attempt), let problem = ServerProblem(error, at: server) else { return false }
                serverProblem = problem
                return false
            }
            guard signInAttempt == attempt else { return false }
        }
        let answer: SignInAnswer
        do {
            answer = try await request(client, device)
        } catch {
            guard finish(attempt), let error = error as? APIError else { return false }
            signInProblem = error
            return false
        }
        guard finish(attempt) else {
            try? await makeClient(origin, answer.token).signOut()
            return false
        }
        phase = .confirmPairing(CheckedServer(address: server, info: info), answer)
        return true
    }

    private func finish(_ attempt: UUID) -> Bool {
        guard signInAttempt == attempt else { return false }
        signInAttempt = nil
        return phase == .setup
    }

    func checkSession() async {
        guard case .signedIn(let session) = phase else { return }
        guard let client = client(for: session) else {
            endSession(session)
            return
        }
        let answer: Connection
        do {
            _ = try await client.me()
            answer = .connected(version: try await client.info().version)
        } catch {
            guard phase == .signedIn(session) else { return }
            switch error {
            case is CancellationError: break
            case APIError.unauthorized: endSession(session)
            default: connection = .notReachable
            }
            return
        }
        guard phase == .signedIn(session) else { return }
        connection = answer
    }

    private func client(for session: SavedSession) -> (any ServerAPI)? {
        URL(string: session.origin).map { makeClient($0, session.token) }
    }

    private func unsavedClient(_ server: CheckedServer, _ answer: SignInAnswer) -> (any ServerAPI)? {
        URL(string: server.address.origin).map { makeClient($0, answer.token) }
    }

    func startBackup() {
        if case .signedIn(let session) = phase { backup?.start(for: session) }
    }

    func libraryChanged() {
        if case .signedIn(let session) = phase { backup?.startSoon(for: session) }
    }

    private func endSession(_ session: SavedSession) {
        backup?.signOut()
        try? sessionStore.delete()
        checkedServer = nil
        connection = nil
        address = session.origin
        username = session.username
        deviceName = session.deviceName
        phase = .setup
    }

    func signOut() async {
        guard case .signedIn(let session) = phase else { return }
        let client = client(for: session)
        endSession(session)
        try? await client?.signOut()
    }

    func replaceServer(_ link: PairLink) async {
        guard case .signedIn(let session) = phase, replacingLink == link else { return }
        let client = client(for: session)
        endSession(session)
        pairingLink = link
        try? await client?.signOut()
    }

    func keepServer() {
        replacingLink = nil
    }

    func dismissLinkProblem() {
        linkProblem = nil
    }

    func confirm() {
        guard case .confirmPairing(let server, let answer) = phase else { return }
        let session = SavedSession(
            origin: server.address.origin, token: answer.token, username: answer.user.username,
            deviceId: answer.device.id, deviceName: answer.device.name)
        do {
            try sessionStore.save(session)
        } catch {
            saveFailed = true
            return
        }
        // An earlier account's session that couldn't be read never signed out.
        backup?.signOut()
        phase = .signedIn(session)
    }

    func decline() async {
        guard case .confirmPairing(let server, let answer) = phase else { return }
        let client = unsavedClient(server, answer)
        checkedServer = nil
        address = ""
        phase = .setup
        try? await client?.signOut()
    }
}
