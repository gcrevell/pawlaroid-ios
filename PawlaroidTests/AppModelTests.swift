import SwiftUI
import Synchronization
import Testing
@testable import Pawlaroid

private let pawlaroid = ServerInfo(version: "2026.11.3", setupNeeded: false)
private let alexAccount = User(id: 1, username: "alex", isAdmin: true, createdAt: "2026-11-01T09:00:00.000Z")

private let newAnswer = SignInAnswer(user: alexAccount, token: "new-token", device: .init(id: 8, name: "iPhone"))
private let installID = "0F8FAD5B-D9CB-469F-A165-70867728950E"
private let wrongPassword = "That username and password don't match an account."
private let badDeviceName = "A device name is 1 to 64 characters, not counting spaces around it."
private let wrongCode = "That code is wrong, was used or expired. Make a new one on the Devices page."
private let tooManyTries = "Too many failed sign-ins. Try again in 15 minutes."

private final class FakeServer: ServerAPI, Sendable {
    struct Answers {
        var info: Result<ServerInfo, any Error> = .success(pawlaroid)
        var me: Result<User, any Error> = .success(alexAccount)
        var signIn: Result<SignInAnswer, any Error> = .success(newAnswer)
        var signOut: Result<Void, any Error> = .success(())
        var duringMe: (@MainActor @Sendable () async -> Void)?
        var duringSignIn: (@MainActor @Sendable () async -> Void)?
        var duringSignOut: (@MainActor @Sendable () async -> Void)?
    }

    struct Client: Equatable {
        let origin: URL
        let token: String?
    }

    struct SignIn: Equatable {
        let username: String
        let password: String
        let device: DeviceBody
    }

    struct Pairing: Equatable {
        let code: String
        let device: DeviceBody
    }

    struct Calls: Equatable {
        var clients: [Client] = []
        var info = 0
        var me = 0
        var signIns: [SignIn] = []
        var pairings: [Pairing] = []
        var signOut = 0
    }

    private let state: Mutex<(answers: Answers, calls: Calls)>

    init(_ info: Result<ServerInfo, any Error> = .success(pawlaroid)) {
        state = Mutex((Answers(info: info), Calls()))
    }

    var answers: Answers {
        get { state.withLock { $0.answers } }
        set { state.withLock { $0.answers = newValue } }
    }

    var calls: Calls { state.withLock { $0.calls } }

    func makeClient(for origin: URL, token: String?) -> any ServerAPI {
        state.withLock { $0.calls.clients.append(Client(origin: origin, token: token)) }
        return self
    }

    func info() async throws -> ServerInfo {
        try state.withLock { $0.calls.info += 1; return $0.answers.info }.get()
    }

    func me() async throws -> User {
        let interruption = state.withLock { $0.calls.me += 1; return $0.answers.duringMe.take() }
        await interruption?()
        return try state.withLock { $0.answers.me }.get()
    }

    func signIn(username: String, password: String, device: DeviceBody) async throws -> SignInAnswer {
        let interruption = state.withLock {
            $0.calls.signIns.append(SignIn(username: username, password: password, device: device))
            return $0.answers.duringSignIn.take()
        }
        await interruption?()
        return try state.withLock { $0.answers.signIn }.get()
    }

    func signIn(pairingCode: PairingCode, device: DeviceBody) async throws -> SignInAnswer {
        let interruption = state.withLock {
            $0.calls.pairings.append(Pairing(code: pairingCode.value, device: device))
            return $0.answers.duringSignIn.take()
        }
        await interruption?()
        return try state.withLock { $0.answers.signIn }.get()
    }

    func signOut() async throws {
        let interruption = state.withLock { $0.calls.signOut += 1; return $0.answers.duringSignOut.take() }
        await interruption?()
        try state.withLock { $0.answers.signOut }.get()
    }
}

private protocol InfoOnlyServer: ServerAPI {}

extension InfoOnlyServer {
    func me() async throws -> User {
        Issue.record("\(Self.self) answers only info()")
        throw CancellationError()
    }

    func signIn(username: String, password: String, device: DeviceBody) async throws -> SignInAnswer {
        Issue.record("\(Self.self) answers only info()")
        throw CancellationError()
    }

    func signIn(pairingCode: PairingCode, device: DeviceBody) async throws -> SignInAnswer {
        Issue.record("\(Self.self) answers only info()")
        throw CancellationError()
    }

    func signOut() async throws {
        Issue.record("\(Self.self) answers only info()")
    }
}

private final class FakeSessionStore: SessionStore, Sendable {
    struct Calls: Equatable {
        var reads = 0
        var saves: [SavedSession] = []
        var deletes = 0
    }

    private let answer: Result<SavedSession?, any Error>
    private let recorded = Mutex(Calls())
    let failsToSave = Mutex(false)

    init(_ answer: Result<SavedSession?, any Error> = .success(nil)) {
        self.answer = answer
    }

    var calls: Calls { recorded.withLock { $0 } }

    func read() throws -> SavedSession? {
        recorded.withLock { $0.reads += 1 }
        return try answer.get()
    }

    func save(_ session: SavedSession) throws {
        if failsToSave.withLock({ $0 }) { throw KeychainError(call: "SecItemAdd", status: -34018) }
        recorded.withLock { $0.saves.append(session) }
    }

    func delete() throws {
        recorded.withLock { $0.deletes += 1 }
    }
}

private let alex = SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 7, deviceName: "Work iPhone")

private final class WaitingServer: InfoOnlyServer, Sendable {
    let infoWasCalled: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let asked = Mutex<[URL]>([])
    private let waiting = Mutex<[CheckedContinuation<ServerInfo, any Error>]>([])
    private let firstAnswer: ServerInfo?
    private let calls = Mutex(0)

    init(firstAnswer: ServerInfo? = nil) {
        self.firstAnswer = firstAnswer
        (infoWasCalled, signal) = AsyncStream.makeStream()
    }

    var origins: [URL] { asked.withLock { $0 } }

    func makeClient(for origin: URL, token: String?) -> any ServerAPI {
        asked.withLock { $0.append(origin) }
        return self
    }

    func info() async throws -> ServerInfo {
        if let firstAnswer, calls.withLock({ $0 += 1; return $0 }) == 1 { return firstAnswer }
        return try await withCheckedThrowingContinuation { continuation in
            waiting.withLock { $0.append(continuation) }
            signal.yield()
        }
    }

    func answer(with info: ServerInfo) {
        takeWaiting()?.resume(returning: info)
    }

    func fail(with error: any Error) {
        takeWaiting()?.resume(throwing: error)
    }

    private func takeWaiting() -> CheckedContinuation<ServerInfo, any Error>? {
        waiting.withLock { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

private final class AnswerSequence: InfoOnlyServer, Sendable {
    private let answers: Mutex<[Result<ServerInfo, any Error>]>

    init(_ answers: [Result<ServerInfo, any Error>]) {
        self.answers = Mutex(answers)
    }

    func info() async throws -> ServerInfo {
        try answers.withLock { $0.removeFirst() }.get()
    }
}

private final class FakePhotoReader: Sendable {
    private let interruption = Mutex<(@MainActor @Sendable () async -> Void)?>(nil)
    private let photos = Mutex<[Data]>([])

    var reads: [Data] { photos.withLock { $0 } }

    func interruptFirstRead(with work: @escaping @MainActor @Sendable () async -> Void) {
        interruption.withLock { $0 = work }
    }

    func read(_ photo: Data) async throws(PairLink.Refusal) -> PairLink? {
        photos.withLock { $0.append(photo) }
        await interruption.withLock { $0.take() }?()
        return try QRCodeReader.pairLink(in: [String(decoding: photo, as: UTF8.self)])
    }
}

private let noQRCode = Data("no code here".utf8)
private let photoOfNewerLink = Data("pawlaroid://pair?server=http%3A%2F%2F192.168.1.21%3A7875&code=AAAA-BBBB-CCCC".utf8)
private let photoOfLinkWithoutCode = Data("pawlaroid://pair?server=http%3A%2F%2F192.168.1.20%3A7875".utf8)

private let noAccounts = ServerInfo(version: "2026.11.3", setupNeeded: true)

@MainActor
struct AppModelTests {
    private func model(using server: FakeServer, typing address: String = "192.168.1.20:7875") -> AppModel {
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = address
        return model
    }

    @Test("Launching with nothing saved shows Setup at Welcome, and reads the store once")
    func launchWithNoSession() {
        let store = FakeSessionStore()
        let model = AppModel(sessionStore: store)
        #expect(model.phase == .setup)
        #expect(model.step == .server)
        #expect(model.address.isEmpty)
        #expect(store.calls == .init(reads: 1))
    }

    @Test("Launching with a saved session shows Signed in at once, with no client made")
    func launchWithSession() {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        let model = AppModel(sessionStore: store, makeClient: server.makeClient(for:token:))
        #expect(model.phase == .signedIn(alex))
        #expect(store.calls == .init(reads: 1))
        #expect(server.calls.clients.isEmpty)
    }

    @Test("A read that fails shows Setup at Welcome")
    func launchWithFailedRead() {
        let store = FakeSessionStore(.failure(KeychainError(call: "SecItemCopyMatching", status: -25308)))
        let model = AppModel(sessionStore: store)
        #expect(model.phase == .setup)
        #expect(model.step == .server)
        #expect(model.address.isEmpty)
        #expect(store.calls.reads == 1)
    }

    @Test("The typed address reaches the client as its origin, and info is asked once")
    func typedAddressBecomesOrigin() async {
        let server = FakeServer()
        await model(using: server).checkServer()
        #expect(server.calls.clients == [.init(origin: URL(string: "http://192.168.1.20:7875")!, token: nil)])
        #expect(server.calls.info == 1)
    }

    @Test("A Pawlaroid's answer marks card 1 done with the address and version, and opens card 2")
    func pawlaroidAnswerFinishesCardOne() async {
        let model = model(using: FakeServer())
        await model.checkServer()
        #expect(model.step == .account)
        #expect(model.checkedServer?.info == pawlaroid)
        #expect(model.checkedServer?.shownAddress == "192.168.1.20:7875")
        #expect(!model.isChecking)
        #expect(!model.canCheck)
    }

    @Test("Change opens card 1 again with the typed text kept")
    func changeReopensCardOne() async {
        let model = model(using: FakeServer())
        await model.checkServer()
        model.change()
        #expect(model.step == .server)
        #expect(model.address == "192.168.1.20:7875")
        #expect(model.canCheck)
    }

    @Test("A failure and a refused address leave card 1 open", arguments: [
        ("an error", "192.168.1.20:7875", .failure(APIError.unreachable), 1, .unreachable(isLocal: true)),
        ("a refused address", "http://pi.lan", .success(pawlaroid), 0, .refused(.plainHTTPNotLocal(host: "pi.lan"))),
    ] as [(String, String, Result<ServerInfo, any Error>, Int, AppModel.ServerProblem?)])
    func failuresLeaveCardOneOpen(
        _: String, address: String, answer: Result<ServerInfo, any Error>, clientsMade: Int, problem: AppModel.ServerProblem?
    ) async {
        let server = FakeServer(answer)
        let model = model(using: server, typing: address)
        await model.checkServer()
        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
        #expect(!model.isChecking)
        #expect(server.calls.clients.count == clientsMade)
        #expect(server.calls.info == clientsMade)
        #expect(model.serverProblem == problem)
    }

    @Test("An unreachable server's message mentions Local Network only for a local address", arguments: [
        ("192.168.1.20:7875", true), ("https://192.168.1.20:7875", true), ("pawlaroid.example.com", false),
    ])
    func unreachableMessage(address: String, isLocal: Bool) async throws {
        let model = model(using: FakeServer(.failure(APIError.unreachable)), typing: address)
        await model.checkServer()
        let problem = try #require(model.serverProblem)
        #expect(problem == .unreachable(isLocal: isLocal))
        #expect(problem.message.contains("Local Network") == isLocal)
    }

    @Test("Any other error is a server that isn't a Pawlaroid", arguments: [
        APIError.notPawlaroid, APIError.server(nil, status: 500), URLError(.badServerResponse),
    ] as [any Error])
    func otherErrorsAreNotPawlaroid(error: any Error) async {
        let model = model(using: FakeServer(.failure(error)))
        await model.checkServer()
        #expect(model.serverProblem == .notPawlaroid)
    }

    @Test("A canceled check shows no problem")
    func canceledCheckShowsNothing() async {
        let model = model(using: FakeServer(.failure(CancellationError())))
        await model.checkServer()
        #expect(model.serverProblem == nil)
        #expect(model.step == .server)
    }

    @Test("A blank address shows no problem")
    func blankAddressShowsNothing() async {
        let model = model(using: FakeServer(), typing: "  ")
        await model.checkServer()
        #expect(model.serverProblem == nil)
    }

    @Test("Editing the address clears the problem, and so does clearing it")
    func editingClearsProblem() async {
        let model = model(using: FakeServer(.failure(APIError.unreachable)))
        await model.checkServer()
        #expect(model.serverProblem != nil)
        model.address = "192.168.1.21:7875"
        #expect(model.serverProblem == nil)

        await model.checkServer()
        #expect(model.serverProblem != nil)
        model.address = ""
        #expect(model.serverProblem == nil)
    }

    @Test("Setting the address to the text already there keeps the problem")
    func unchangedAddressKeepsProblem() async {
        let model = model(using: FakeServer(.failure(APIError.unreachable)))
        await model.checkServer()
        model.address = "192.168.1.20:7875"
        #expect(model.serverProblem == .unreachable(isLocal: true))
    }

    @Test("A new check clears the old problem")
    func newCheckClearsProblem() async {
        let server = AnswerSequence([.failure(APIError.unreachable), .success(pawlaroid)])
        let model = AppModel(sessionStore: FakeSessionStore()) { _, _ in server }
        model.address = "192.168.1.20:7875"
        await model.checkServer()
        #expect(model.serverProblem == .unreachable(isLocal: true))
        await model.checkServer()
        #expect(model.serverProblem == nil)
        #expect(model.step == .account)
    }

    @Test("A failure that arrives after the field changed shows no problem", .timeLimit(.minutes(1)))
    func failureAfterFieldChanged() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()

        let check = Task { await model.checkServer() }
        await infoWasCalled.next()
        model.address = "192.168.1.21:7875"
        server.fail(with: APIError.unreachable)
        await check.value

        #expect(model.serverProblem == nil)
    }

    @Test("Each problem's wording", arguments: [
        (AppModel.ServerProblem.refused(.plainHTTPNotLocal(host: "pi.lan")), "Use https for pi.lan",
         "Plain http only works for a local address, like 192.168.1.20 or pi.local. Use your Pi's IP address instead, or set up https.", "lock.open"),
        (.refused(.path), "Leave out the path",
         "Pawlaroid needs only the server's address, like pi.local:7875 or pawlaroid.example.com. Delete the path, like /devices, and anything after it.", nil),
        (.refused(.query), "Leave out the query",
         "Pawlaroid needs only the server's address, like pi.local:7875 or pawlaroid.example.com. Delete the ? and anything after it.", nil),
        (.refused(.fragment), "Leave out the #",
         "Pawlaroid needs only the server's address, like pi.local:7875 or pawlaroid.example.com. Delete the # and anything after it.", nil),
        (.refused(.userInfo), "Leave out the username",
         "Pawlaroid needs only the server's address, like pi.local:7875 or pawlaroid.example.com. Delete the name and @, and sign in on the next step.", nil),
        (.refused(.unsupportedScheme), "Use http or https",
         "Start the address with https://, or http:// for a local address, or leave that part out, like pi.local:7875.", nil),
        (.refused(.invalid), "Check the address",
         "This doesn't look like a server address. Type one like pi.local:7875, 192.168.1.20:7875 or pawlaroid.example.com.", nil),
        (.unreachable(isLocal: false), "Couldn't reach the server", "Check the address and your connection, then try again.", "wifi.exclamationmark"),
        (.unreachable(isLocal: true), "Couldn't reach the server",
         "Check the address and your connection, and that Local Network is on for Pawlaroid in Settings. Then try again.", "wifi.exclamationmark"),
        (.notPawlaroid, "Not a Pawlaroid server",
         "This address doesn't answer like a Pawlaroid server. Check the address and its port, then try again.", nil),
    ] as [(AppModel.ServerProblem, String, String, String?)])
    func wording(problem: AppModel.ServerProblem, title: String, message: String, systemImage: String?) {
        #expect(problem.title == title)
        #expect(problem.message == message)
        #expect(problem.systemImage == systemImage)
    }

    @Test("The help line follows what's typed", arguments: [
        ("", nil, false, "The address you open Pawlaroid at in a browser."),
        ("   ", nil, false, "The address you open Pawlaroid at in a browser."),
        ("http://pi.lan", nil, false, "The address you open Pawlaroid at in a browser."),
        ("192.168.1.20:7875", "http://192.168.1.20:7875", true, "A local address, so Pawlaroid will use http://192.168.1.20:7875"),
        ("pi.local:7875", "http://pi.local:7875", true, "A local address, so Pawlaroid will use http://pi.local:7875"),
        ("http://192.168.1.20:7875", "http://192.168.1.20:7875", true, "A local address, so Pawlaroid will use http://192.168.1.20:7875"),
        ("https://192.168.1.20:7875", "https://192.168.1.20:7875", false, "Pawlaroid will use https://192.168.1.20:7875"),
        ("pawlaroid.example.com", "https://pawlaroid.example.com", false, "Pawlaroid will use https://pawlaroid.example.com"),
        ("192.168.1", "https://192.168.1", false, "Pawlaroid will use https://192.168.1"),
    ] as [(String, String?, Bool, String)])
    func helpLine(typed: String, origin: String?, isLocal: Bool, text: String) {
        let model = AppModel(sessionStore: FakeSessionStore())
        model.address = typed
        #expect(model.addressHelp == AppModel.AddressHelp(origin: origin, isLocal: isLocal))
        #expect(model.addressHelp.text == text)
    }

    @Test("A second check while the first is waiting does nothing", .timeLimit(.minutes(1)))
    func secondCheckWhileWaiting() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()

        let first = Task { await model.checkServer() }
        await infoWasCalled.next()
        #expect(model.isChecking)
        #expect(!model.canCheck)

        await model.checkServer()
        #expect(server.origins.count == 1)

        server.answer(with: pawlaroid)
        await first.value
        #expect(model.step == .account)
        #expect(!model.isChecking)
    }

    @Test("An answer that arrives after the field changed is dropped", .timeLimit(.minutes(1)))
    func answerAfterFieldChanged() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()

        let check = Task { await model.checkServer() }
        await infoWasCalled.next()
        model.address = "192.168.1.21:7875"
        server.answer(with: pawlaroid)
        await check.value

        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
        #expect(!model.isChecking)
        #expect(model.address == "192.168.1.21:7875")
    }

    @Test("A server with no accounts keeps its address and version, and card 2 stays dimmed")
    func setupNeededShowsNoAccounts() async {
        let model = model(using: FakeServer(.success(noAccounts)))
        await model.checkServer()
        #expect(model.step == .noAccounts)
        #expect(model.step != .account)
        #expect(model.checkedServer?.info == noAccounts)
        #expect(model.checkedServer?.shownAddress == "192.168.1.20:7875")
        #expect(model.serverProblem == nil)
        #expect(model.canCheck)
    }

    @Test("Check again opens card 2 once the server has an account")
    func checkAgainOpensCardTwo() async {
        let server = FakeServer(.success(noAccounts))
        let model = model(using: server)
        await model.checkServer()
        server.answers.info = .success(pawlaroid)
        await model.checkServer()
        #expect(model.step == .account)
        #expect(server.calls.info == 2)
        #expect(server.calls.clients.map(\.origin) == Array(repeating: URL(string: "http://192.168.1.20:7875")!, count: 2))
    }

    @Test("Check again with no account yet stays on the warning")
    func checkAgainStaysWithoutAccounts() async {
        let server = FakeServer(.success(noAccounts))
        let model = model(using: server)
        await model.checkServer()
        await model.checkServer()
        #expect(model.step == .noAccounts)
        #expect(server.calls.info == 2)
    }

    @Test("A failed Check again reopens card 1 with the problem")
    func failedCheckAgainReopensCardOne() async {
        let server = FakeServer(.success(noAccounts))
        let model = model(using: server)
        await model.checkServer()
        server.answers.info = .failure(APIError.unreachable)
        await model.checkServer()
        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
        #expect(model.serverProblem == .unreachable(isLocal: true))
    }

    @Test("Change while Check again is waiting drops the answer", .timeLimit(.minutes(1)))
    func changeDuringCheckAgain() async {
        let server = WaitingServer(firstAnswer: noAccounts)
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()
        await model.checkServer()
        #expect(model.step == .noAccounts)

        let again = Task { await model.checkServer() }
        await infoWasCalled.next()
        model.change()
        server.answer(with: pawlaroid)
        await again.value

        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
    }

    private func signedInModel(_ server: FakeServer, store: FakeSessionStore = FakeSessionStore(.success(alex))) -> AppModel {
        AppModel(sessionStore: store, makeClient: server.makeClient(for:token:))
    }

    @Test("A good check makes one client with the saved token, asks me and info once, and shows Connected with the version")
    func goodSessionCheck() async {
        let server = FakeServer()
        let model = signedInModel(server)
        await model.checkSession()
        #expect(server.calls == .init(clients: [.init(origin: URL(string: alex.origin)!, token: alex.token)], info: 1, me: 1))
        #expect(model.phase == .signedIn(alex))
        #expect(model.connection == .connected(version: "2026.11.3"))
    }

    @Test("A 401 after a good check goes to Setup with the address filled in, the session deleted and Connected cleared")
    func unauthorizedSessionCheck() async {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        let model = signedInModel(server, store: store)
        await model.checkSession()
        #expect(model.connection == .connected(version: "2026.11.3"))

        server.answers.me = .failure(APIError.unauthorized(nil))
        await model.checkSession()
        #expect(model.phase == .setup)
        #expect(model.address == alex.origin)
        #expect(model.step == .server)
        #expect(store.calls.deletes == 1)
        #expect(model.connection == nil)
    }

    @Test("An unreachable server keeps Signed in, shows Not reachable and deletes nothing")
    func unreachableSessionCheck() async {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        server.answers.me = .failure(APIError.unreachable)
        let model = signedInModel(server, store: store)
        await model.checkSession()
        #expect(model.phase == .signedIn(alex))
        #expect(model.connection == .notReachable)
        #expect(store.calls.deletes == 0)
    }

    @Test("Any other error shows Not reachable and keeps Signed in", arguments: [
        APIError.server(nil, status: 500), APIError.rateLimited(nil), APIError.notPawlaroid, URLError(.badServerResponse),
    ] as [any Error])
    func otherErrorSessionCheck(error: any Error) async {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        server.answers.info = .failure(error)
        let model = signedInModel(server, store: store)
        await model.checkSession()
        #expect(model.phase == .signedIn(alex))
        #expect(model.connection == .notReachable)
        #expect(store.calls.deletes == 0)
    }

    @Test("A canceled check changes nothing")
    func canceledSessionCheck() async {
        let server = FakeServer()
        server.answers.me = .failure(CancellationError())
        let model = signedInModel(server)
        await model.checkSession()
        #expect(model.phase == .signedIn(alex))
        #expect(model.connection == nil)
    }

    @Test("A second check turns Not reachable back into Connected")
    func reachableAgain() async {
        let server = FakeServer()
        server.answers.me = .failure(APIError.unreachable)
        let model = signedInModel(server)
        await model.checkSession()
        #expect(model.connection == .notReachable)

        server.answers.me = .success(alexAccount)
        await model.checkSession()
        #expect(model.connection == .connected(version: "2026.11.3"))
    }

    @Test("The server's version stays while it's not reachable, and goes when the session ends", .timeLimit(.minutes(1)))
    func lastKnownServerVersion() async {
        let server = FakeServer()
        let model = signedInModel(server)
        #expect(model.serverVersion == nil)
        await model.checkSession()
        #expect(model.serverVersion == "2026.11.3")

        server.answers.me = .failure(APIError.unreachable)
        await model.checkSession()
        #expect(model.connection == .notReachable)
        #expect(model.serverVersion == "2026.11.3")

        await model.signOut()
        #expect(model.serverVersion == nil)
    }

    @Test("The check runs once each time the app comes to the front", .timeLimit(.minutes(1)))
    func checkOnComingToFront() async throws {
        let server = FakeServer()
        let model = signedInModel(server)
        func root(_ phase: ScenePhase) -> some View {
            SignedInRoot(session: alex).environment(model).environment(\.scenePhase, phase)
        }
        let host = UIHostingController(rootView: root(.inactive))
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        for (phase, checks) in [(ScenePhase.inactive, 0), (.active, 1), (.inactive, 1), (.background, 1), (.inactive, 1), (.active, 2)] {
            host.rootView = root(phase)
            while server.calls.me < checks { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(100))
            #expect(server.calls.me == checks)
        }
    }

    @Test("An answer that arrives after the session ended changes nothing", arguments: [
        .success(alexAccount), .failure(APIError.unauthorized(nil)), .failure(APIError.unreachable),
    ] as [Result<User, any Error>])
    func answerAfterSessionEnded(answer: Result<User, any Error>) async {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        server.answers.me = answer
        let model = signedInModel(server, store: store)
        server.answers.duringMe = { model.phase = .setup }
        await model.checkSession()
        #expect(server.calls.me == 1)
        #expect(model.phase == .setup)
        #expect(model.address.isEmpty)
        #expect(model.connection == nil)
        #expect(store.calls.deletes == 0)
    }

    @Test("A saved origin that isn't a URL goes to Setup with it filled in and the session deleted")
    func unusableOriginSessionCheck() async {
        let store = FakeSessionStore(.success(SavedSession(origin: "http://192.168.1.20:port", token: "token", username: "alex", deviceId: 7, deviceName: "Work iPhone")))
        let server = FakeServer()
        let model = signedInModel(server, store: store)
        await model.checkSession()
        #expect(model.phase == .setup)
        #expect(model.address == "http://192.168.1.20:port")
        #expect(store.calls.deletes == 1)
        #expect(server.calls.clients.isEmpty)
    }

    @Test("Checking while not signed in makes no client")
    func sessionCheckWhileSignedOut() async {
        let server = FakeServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        await model.checkSession()
        #expect(model.phase == .setup)
        #expect(model.connection == nil)
        #expect(server.calls.clients.isEmpty)
    }

    @Test("Signing out calls sign-out once, with the saved session's origin and token")
    func signOutUsesSavedSession() async {
        let server = FakeServer()
        await signedInModel(server).signOut()
        #expect(server.calls.clients == [.init(origin: URL(string: alex.origin)!, token: alex.token)])
        #expect(server.calls.signOut == 1)
    }

    @Test("A sign-out call that fails still deletes the session and shows Setup")
    func signOutFailureStillSignsOut() async {
        let server = FakeServer()
        server.answers.signOut = .failure(APIError.unreachable)
        let store = FakeSessionStore(.success(alex))
        let model = signedInModel(server, store: store)
        await model.signOut()
        #expect(store.calls.deletes == 1)
        #expect(model.phase == .setup)
    }

    @Test("After signing out, Setup is at card 1 with the saved address filled in")
    func signOutOpensSetupWithAddress() async {
        let model = signedInModel(FakeServer())
        await model.signOut()
        #expect(model.phase == .setup)
        #expect(model.address == alex.origin)
        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
    }

    @Test("Signing out deletes the session and shows Setup before the sign-out call goes out")
    func signOutEndsSessionFirst() async {
        let server = FakeServer()
        let store = FakeSessionStore(.success(alex))
        let model = signedInModel(server, store: store)
        server.answers.duringSignOut = {
            #expect(store.calls.deletes == 1)
            #expect(model.phase == .setup)
            #expect(model.address == alex.origin)
        }
        await model.signOut()
        #expect(server.calls.signOut == 1)
    }

    @Test("Signing out while a check waits drops the check's answer", arguments: [
        .success(alexAccount), .failure(APIError.unauthorized(nil)),
    ] as [Result<User, any Error>])
    func signOutWhileChecking(answer: Result<User, any Error>) async {
        let store = FakeSessionStore(.success(alex))
        let server = FakeServer()
        server.answers.me = answer
        let model = signedInModel(server, store: store)
        server.answers.duringMe = { await model.signOut() }
        await model.checkSession()
        #expect(server.calls.signOut == 1)
        #expect(model.phase == .setup)
        #expect(model.address == alex.origin)
        #expect(model.connection == nil)
        #expect(store.calls.deletes == 1)
    }

    @Test("Signing out when not signed in makes no client and deletes nothing")
    func signOutWhenNotSignedIn() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        await AppModel(sessionStore: store, makeClient: server.makeClient(for:token:)).signOut()
        #expect(server.calls.clients.isEmpty)
        #expect(store.calls.deletes == 0)
    }

    private let confirming = AppModel.Phase.confirmPairing(
        .init(address: try! ServerAddress("192.168.1.20:7875"), info: pawlaroid),
        SignInAnswer(user: alexAccount, token: "new-token", device: .init(id: 7, name: "Work iPhone")))

    private let newSession = SavedSession(origin: "http://192.168.1.20:7875", token: "new-token", username: "alex", deviceId: 7, deviceName: "Work iPhone")

    @Test("Back up saves the new session once and shows Signed in")
    func backUpSavesSession() {
        let store = FakeSessionStore()
        let model = AppModel(sessionStore: store)
        model.phase = confirming
        model.confirm()
        #expect(store.calls.saves == [newSession])
        #expect(model.phase == .signedIn(newSession))
        #expect(!model.saveFailed)
    }

    @Test("Nothing is saved on Confirm pairing, or after Don't back up", .timeLimit(.minutes(1)))
    func nothingSavedBeforeBackUp() async {
        let store = FakeSessionStore()
        let model = AppModel(sessionStore: store, makeClient: FakeServer().makeClient(for:token:))
        model.phase = confirming
        #expect(store.calls.saves.isEmpty)
        await model.decline()
        #expect(store.calls.saves.isEmpty)
        #expect(store.calls.deletes == 0)
    }

    @Test("Don't back up signs the new token out on a client for the server, and goes back to Welcome", .timeLimit(.minutes(1)))
    func declineSignsOutAndGoesToWelcome() async {
        let server = FakeServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        await model.checkServer()
        let clientsBefore = server.calls.clients.count
        model.phase = confirming
        await model.decline()
        #expect(Array(server.calls.clients.dropFirst(clientsBefore)) == [.init(origin: URL(string: "http://192.168.1.20:7875")!, token: "new-token")])
        #expect(server.calls.signOut == 1)
        #expect(model.phase == .setup)
        #expect(model.address == "")
        #expect(model.checkedServer == nil)
        #expect(model.step == .server)
    }

    @Test("Don't back up goes back to Welcome even when the sign-out call fails", .timeLimit(.minutes(1)))
    func declineWithFailedCall() async {
        let server = FakeServer()
        server.answers.signOut = .failure(APIError.unreachable)
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.phase = confirming
        await model.decline()
        #expect(server.calls.signOut == 1)
        #expect(model.phase == .setup)
        #expect(model.address == "")
    }

    @Test("A failed save stays on Confirm pairing, and a second Back up that works shows Signed in")
    func failedSaveThenRetry() {
        let store = FakeSessionStore()
        store.failsToSave.withLock { $0 = true }
        let model = AppModel(sessionStore: store)
        model.phase = confirming
        model.confirm()
        #expect(model.phase == confirming)
        #expect(model.saveFailed)
        #expect(store.calls.saves.isEmpty)

        store.failsToSave.withLock { $0 = false }
        model.confirm()
        #expect(model.phase == .signedIn(newSession))
        #expect(!model.saveFailed)
        #expect(store.calls.saves == [newSession])
    }

    @Test("A failed save isn't shown on the next Confirm pairing")
    func saveFailedClearsWithNextSignIn() throws {
        let store = FakeSessionStore()
        store.failsToSave.withLock { $0 = true }
        let model = AppModel(sessionStore: store)
        model.phase = confirming
        model.confirm()
        #expect(model.saveFailed)

        let answer = SignInAnswer(user: alexAccount, token: "other-token", device: .init(id: 8, name: "Work iPhone"))
        model.phase = .confirmPairing(.init(address: try ServerAddress("pi.local:7875"), info: pawlaroid), answer)
        #expect(!model.saveFailed)
    }

    @Test("Don't back up after a failed save leaves no failure behind", .timeLimit(.minutes(1)))
    func declineAfterFailedSave() async {
        let store = FakeSessionStore()
        store.failsToSave.withLock { $0 = true }
        let model = AppModel(sessionStore: store, makeClient: FakeServer().makeClient(for:token:))
        model.phase = confirming
        model.confirm()
        await model.decline()
        #expect(model.phase == .setup)
        #expect(!model.saveFailed)
    }

    @Test("Back up and Don't back up do nothing off Confirm pairing", .timeLimit(.minutes(1)), arguments: [
        AppModel.Phase.setup, .signedIn(alex),
    ])
    func confirmAndDeclineOnlyOnConfirmPairing(phase: AppModel.Phase) async {
        let store = FakeSessionStore()
        let server = FakeServer()
        let model = AppModel(sessionStore: store, makeClient: server.makeClient(for:token:))
        model.phase = phase
        model.confirm()
        await model.decline()
        #expect(model.phase == phase)
        #expect(store.calls.saves.isEmpty)
        #expect(store.calls.deletes == 0)
        #expect(server.calls == .init())
    }

    @Test("Don't back up shows Welcome before the sign-out call goes out", .timeLimit(.minutes(1)))
    func declineLeavesFirst() async {
        let server = FakeServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.phase = confirming
        server.answers.duringSignOut = {
            #expect(model.phase == .setup)
            #expect(model.address.isEmpty)
        }
        await model.decline()
        #expect(server.calls.signOut == 1)
    }

    private func checkedModel(
        _ server: FakeServer, store: FakeSessionStore = FakeSessionStore(),
        installID: @escaping @Sendable () throws -> String = { installID }
    ) async -> AppModel {
        let model = AppModel(sessionStore: store, makeClient: server.makeClient(for:token:), installID: installID)
        model.address = "192.168.1.20:7875"
        await model.checkServer()
        model.username = "alex"
        model.password = " correct horse battery "
        return model
    }

    private let localOrigin = URL(string: "http://192.168.1.20:7875")!

    @Test("Sign in sends the install ID, the trimmed Device name and the model, with the username and password as typed", .timeLimit(.minutes(1)))
    func signInSendsDeviceBody() async {
        let server = FakeServer()
        let model = await checkedModel(server)
        model.deviceName = "  Work iPhone \n"
        await model.signIn()
        #expect(server.calls.signIns == [.init(
            username: "alex", password: " correct horse battery ",
            device: DeviceBody(installId: installID, name: "Work iPhone", model: DeviceModel.identifier))])
        #expect(server.calls.clients == [.init(origin: localOrigin, token: nil), .init(origin: localOrigin, token: nil)])
    }

    @Test("Sign in is off for an empty Device name, and sends nothing", .timeLimit(.minutes(1)), arguments: ["", "   ", " \n\t "])
    func signInOffForEmptyDeviceName(name: String) async {
        let server = FakeServer()
        let model = await checkedModel(server)
        #expect(model.canSignIn)
        model.deviceName = name
        #expect(!model.canSignIn)
        await model.signIn()
        #expect(server.calls.signIns.isEmpty)
    }

    @Test("Sign in is off on the server and no-accounts steps, and sends nothing", .timeLimit(.minutes(1)), arguments: [false, true])
    func signInOffBeforeAnAccountStep(hasNoAccounts: Bool) async {
        let server = FakeServer(.success(hasNoAccounts ? noAccounts : pawlaroid))
        let model = await checkedModel(server)
        if !hasNoAccounts { model.change() }
        #expect(model.step == (hasNoAccounts ? .noAccounts : .server))
        #expect(!model.canSignIn)
        await model.signIn()
        #expect(server.calls.signIns.isEmpty)
    }

    @Test("Sign in sends nothing while signed in or on Confirm pairing, even with a checked server", .timeLimit(.minutes(1)))
    func signInOnlyOnSetup() async {
        let server = FakeServer()
        let model = await checkedModel(server)
        for phase in [AppModel.Phase.signedIn(alex), confirming] {
            model.phase = phase
            #expect(model.checkedServer != nil)
            await model.signIn()
            #expect(model.phase == phase)
        }
        #expect(server.calls.signIns.isEmpty)
    }

    @Test("A 201 shows Confirm pairing with the checked server and the answer, saves nothing, clears the password and keeps the username", .timeLimit(.minutes(1)))
    func signInShowsConfirmPairing() async throws {
        let store = FakeSessionStore()
        let model = await checkedModel(FakeServer(), store: store)
        let server = try #require(model.checkedServer)
        await model.signIn()
        #expect(model.phase == .confirmPairing(server, newAnswer))
        #expect(store.calls.saves.isEmpty)
        #expect(model.password.isEmpty)
        #expect(model.username == "alex")
        #expect(!model.isSigningIn)
    }

    @Test("While a sign-in waits, Sign in is off and a second one sends nothing", .timeLimit(.minutes(1)))
    func secondSignInWhileWaiting() async {
        let server = FakeServer()
        let model = await checkedModel(server)
        server.answers.duringSignIn = {
            #expect(model.isSigningIn)
            #expect(!model.canSignIn)
            await model.signIn()
            #expect(server.calls.signIns.count == 1)
        }
        await model.signIn()
        #expect(server.calls.signIns.count == 1)
        #expect(!model.isSigningIn)
    }

    @Test("A 201 that arrives after Change leaves Setup at the server step, saves nothing and signs the new token out", .timeLimit(.minutes(1)))
    func answerAfterChangeIsSignedOut() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        let clientsBefore = server.calls.clients.count
        server.answers.duringSignIn = { model.change() }
        server.answers.duringSignOut = { #expect(!model.isSigningIn) }
        await model.signIn()
        #expect(model.phase == .setup)
        #expect(model.step == .server)
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
        #expect(Array(server.calls.clients.dropFirst(clientsBefore)) == [
            .init(origin: localOrigin, token: nil), .init(origin: localOrigin, token: "new-token"),
        ])
    }

    @Test("A 201 that arrives once the phase has moved on keeps that phase, saves nothing and signs the new token out", .timeLimit(.minutes(1)))
    func answerAfterPhaseMovedIsSignedOut() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        server.answers.duringSignIn = { model.phase = .signedIn(alex) }
        await model.signIn()
        #expect(model.phase == .signedIn(alex))
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
    }

    @Test("An install ID that can't be read sends nothing and leaves Sign in on", .timeLimit(.minutes(1)))
    func installIDFailureSendsNothing() async {
        let server = FakeServer()
        let model = await checkedModel(server) { throw KeychainError(call: "SecItemCopyMatching", status: -25308) }
        await model.signIn()
        #expect(server.calls.signIns.isEmpty)
        #expect(server.calls.clients.count == 1)
        #expect(model.phase == .setup)
        #expect(!model.isSigningIn)
        #expect(model.canSignIn)
    }

    @Test("After Don't back up, the username and Device name are kept and the password is empty", .timeLimit(.minutes(1)))
    func declineKeepsUsernameAndDeviceName() async {
        let model = await checkedModel(FakeServer())
        model.deviceName = "Work iPhone"
        await model.signIn()
        await model.decline()
        #expect(model.phase == .setup)
        #expect(model.username == "alex")
        #expect(model.deviceName == "Work iPhone")
        #expect(model.password.isEmpty)
    }

    @Test("After Sign out, and after a 401 from the session check, the username and Device name are the saved session's", .timeLimit(.minutes(1)))
    func endedSessionFillsUsernameAndDeviceName() async {
        let signedOut = signedInModel(FakeServer())
        await signedOut.signOut()
        #expect(signedOut.username == alex.username)
        #expect(signedOut.deviceName == alex.deviceName)
        #expect(signedOut.password.isEmpty)

        let server = FakeServer()
        server.answers.me = .failure(APIError.unauthorized(nil))
        let refused = signedInModel(server)
        await refused.checkSession()
        #expect(refused.phase == .setup)
        #expect(refused.username == alex.username)
        #expect(refused.deviceName == alex.deviceName)
        #expect(refused.password.isEmpty)
    }

    @Test("A 401 shows the server's message, clears the password, keeps the username, saves nothing and ends no session", .timeLimit(.minutes(1)))
    func unauthorizedSignInShowsMessageAndClearsPassword() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        await model.signIn()
        #expect(server.calls.signIns.count == 1)
        #expect(model.signInProblem == .unauthorized(wrongPassword))
        #expect(model.password.isEmpty)
        #expect(model.username == "alex")
        #expect(model.phase == .setup)
        #expect(model.step == .account)
        #expect(store.calls.saves.isEmpty)
        #expect(store.calls.deletes == 0)
        #expect(server.calls.signOut == 0)
        #expect(!model.isSigningIn)
    }

    @Test("A 400 shows the server's message and keeps the password", .timeLimit(.minutes(1)))
    func rejectedSignInShowsMessage() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.rejected(badDeviceName, status: 400))
        let model = await checkedModel(server)
        await model.signIn()
        #expect(model.signInProblem == .rejected(badDeviceName, status: 400))
        #expect(model.password == " correct horse battery ")
        #expect(model.phase == .setup)
        #expect(!model.isSigningIn)
    }

    @Test("A 429 shows the server's message exactly as sent and keeps the password", .timeLimit(.minutes(1)))
    func rateLimitedSignInShowsMessage() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.rateLimited(tooManyTries))
        let model = await checkedModel(server)
        await model.signIn()
        #expect(model.signInProblem == .rateLimited(tooManyTries))
        #expect(model.password == " correct horse battery ")
        #expect(model.phase == .setup)
        #expect(!model.isSigningIn)
    }

    @Test("A server that can't be reached, a 5xx or a reply that isn't Pawlaroid's shows its message and keeps the password", .timeLimit(.minutes(1)), arguments: [
        APIError.unreachable, .server(nil, status: 500), .notPawlaroid,
    ])
    func otherFailuresShowTheirMessage(error: APIError) async {
        let server = FakeServer()
        server.answers.signIn = .failure(error)
        let model = await checkedModel(server)
        await model.signIn()
        #expect(model.signInProblem == error)
        #expect(model.password == " correct horse battery ")
        #expect(model.phase == .setup)
        #expect(!model.isSigningIn)
    }

    @Test("The next sign-in clears the message while it waits, and a 201 then shows Confirm pairing", .timeLimit(.minutes(1)))
    func nextSignInClearsMessage() async throws {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        let model = await checkedModel(server)
        await model.signIn()
        #expect(model.signInProblem == .unauthorized(wrongPassword))
        server.answers.signIn = .success(newAnswer)
        server.answers.duringSignIn = { #expect(model.signInProblem == nil) }
        await model.signIn()
        #expect(model.signInProblem == nil)
        #expect(try model.phase == .confirmPairing(#require(model.checkedServer), newAnswer))
    }

    @Test("Change clears the message, and checking the same server again doesn't bring it back", .timeLimit(.minutes(1)))
    func changeClearsMessage() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        let model = await checkedModel(server)
        await model.signIn()
        #expect(model.signInProblem == .unauthorized(wrongPassword))
        model.change()
        #expect(model.signInProblem == nil)
        await model.checkServer()
        #expect(model.step == .account)
        #expect(model.signInProblem == nil)
    }

    @Test("A 401 that arrives after Change shows nothing and keeps the password", .timeLimit(.minutes(1)))
    func refusalAfterChangeChangesNothing() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        let model = await checkedModel(server)
        server.answers.duringSignIn = { model.change() }
        await model.signIn()
        #expect(model.signInProblem == nil)
        #expect(model.password == " correct horse battery ")
        #expect(model.step == .server)
        #expect(!model.isSigningIn)
    }

    @Test("A 401 that arrives once the phase has moved on keeps that phase, shows nothing and keeps the password", .timeLimit(.minutes(1)))
    func refusalAfterPhaseMovedChangesNothing() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        let model = await checkedModel(server)
        server.answers.duringSignIn = { model.phase = .signedIn(alex) }
        await model.signIn()
        #expect(model.phase == .signedIn(alex))
        #expect(model.signInProblem == nil)
        #expect(model.password == " correct horse battery ")
        #expect(!model.isSigningIn)
    }

    @Test("QR code turns Sign in off and sends nothing, and Password turns it back on", .timeLimit(.minutes(1)))
    func qrCodeTurnsSignInOff() async {
        let server = FakeServer()
        let model = await checkedModel(server)
        #expect(model.canSignIn)
        model.signInMethod = .qrCode
        #expect(!model.canSignIn)
        await model.signIn()
        #expect(server.calls.signIns.isEmpty)
        model.signInMethod = .password
        #expect(model.canSignIn)
    }

    @Test("Checking the same server again keeps QR code, and Change brings back Password", .timeLimit(.minutes(1)))
    func qrCodeLastsUntilChange() async {
        let model = await checkedModel(FakeServer())
        model.signInMethod = .qrCode
        await model.checkServer()
        #expect(model.step == .account)
        #expect(model.signInMethod == .qrCode)
        model.change()
        #expect(model.signInMethod == .password)
    }

    private func typingModel(_ server: FakeServer, code: String = "7kq2 m9xd pl4r") async -> AppModel {
        let model = await checkedModel(server)
        model.signInMethod = .qrCode
        model.typeCode()
        model.pairingCode = code
        return model
    }

    private let pairedDevice = DeviceBody(installId: installID, name: "Work iPhone", model: DeviceModel.identifier)

    @Test("A code typed in lowercase with spaces is sent as 12 capitals with the device body", .timeLimit(.minutes(1)))
    func pairSendsNormalizedCode() async {
        let server = FakeServer()
        let model = await typingModel(server)
        model.deviceName = " Work iPhone "
        await model.pair()
        #expect(server.calls.pairings == [.init(code: "7KQ2M9XDPL4R", device: pairedDevice)])
        #expect(server.calls.signIns.isEmpty)
        #expect(model.pairingCodeProblem == nil)
        #expect(server.calls.clients == [.init(origin: localOrigin, token: nil), .init(origin: localOrigin, token: nil)])
    }

    @Test("A code of 11 characters shows the problem each time Pair is tapped, and sends nothing", .timeLimit(.minutes(1)))
    func shortCodeShowsProblem() async {
        let server = FakeServer()
        let model = await typingModel(server, code: "7KQ2-M9XD-PL4")
        #expect(model.canPair)
        await model.pair()
        #expect(model.pairingCodeProblem == "A pairing code has 12 letters and numbers")
        #expect(model.pairingCodeProblemCount == 1)
        await model.pair()
        #expect(model.pairingCodeProblemCount == 2)
        #expect(server.calls.pairings.isEmpty)
        #expect(model.phase == .setup)
        #expect(!model.isSigningIn)
    }

    @Test("The problem goes away when the code is edited, comes back for a short code, and a good code is sent once", .timeLimit(.minutes(1)))
    func pairingCodeProblemClears() async {
        let server = FakeServer()
        let model = await typingModel(server, code: "7KQ2")
        await model.pair()
        #expect(model.pairingCodeProblem != nil)
        model.pairingCode = "7KQ2M9XDPL4"
        #expect(model.pairingCodeProblem == nil)
        await model.pair()
        #expect(model.pairingCodeProblem != nil)
        model.pairingCode = "7KQ2M9XDPL4R"
        await model.pair()
        #expect(model.pairingCodeProblem == nil)
        #expect(server.calls.pairings.count == 1)
    }

    @Test("A 201 shows Confirm pairing with the checked server and the answer, and saves nothing", .timeLimit(.minutes(1)))
    func pairShowsConfirmPairing() async throws {
        let store = FakeSessionStore()
        let model = await checkedModel(FakeServer(), store: store)
        let checked = try #require(model.checkedServer)
        model.signInMethod = .qrCode
        model.typeCode()
        model.pairingCode = "7KQ2-M9XD-PL4R"
        await model.pair()
        #expect(model.phase == .confirmPairing(checked, newAnswer))
        #expect(store.calls.saves.isEmpty)
        #expect(model.pairingCode.isEmpty)
        #expect(!model.isSigningIn)
    }

    @Test("A 401 shows the server's message, clears nothing, saves nothing and ends no session", .timeLimit(.minutes(1)))
    func unauthorizedPairShowsMessage() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongCode))
        let model = await typingModel(server)
        await model.pair()
        #expect(model.signInProblem == .unauthorized(wrongCode))
        #expect(model.pairingCode == "7kq2 m9xd pl4r")
        #expect(model.isTypingCode)
        #expect(model.pairingCodeProblem == nil)
        #expect(model.phase == .setup)
        #expect(model.password == " correct horse battery ")
        #expect(!model.isSigningIn)
        #expect(server.calls.signOut == 0)
    }

    @Test("A refusal is gone once Pair finds the code too short, and nothing more is sent", .timeLimit(.minutes(1)))
    func shortCodeClearsOldRefusal() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongCode))
        let model = await typingModel(server)
        await model.pair()
        #expect(model.signInProblem != nil)
        model.pairingCode = "7KQ2"
        await model.pair()
        #expect(model.signInProblem == nil)
        #expect(model.pairingCodeProblem != nil)
        #expect(server.calls.pairings.count == 1)
    }

    @Test("A 201 that arrives after Change leaves Setup at the server step, saves nothing and signs the new token out", .timeLimit(.minutes(1)))
    func pairAnswerAfterChangeIsSignedOut() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        model.signInMethod = .qrCode
        model.typeCode()
        model.pairingCode = "7KQ2-M9XD-PL4R"
        let clientsBefore = server.calls.clients.count
        server.answers.duringSignIn = { model.change() }
        await model.pair()
        #expect(model.phase == .setup)
        #expect(model.step == .server)
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
        #expect(Array(server.calls.clients.dropFirst(clientsBefore)) == [
            .init(origin: localOrigin, token: nil), .init(origin: localOrigin, token: "new-token"),
        ])
    }

    @Test("A 201 that arrives after Change and a check of the same server is signed out, and shows nothing", .timeLimit(.minutes(1)))
    func pairAnswerAfterChangeAndRecheckIsSignedOut() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        model.signInMethod = .qrCode
        model.typeCode()
        model.pairingCode = "7KQ2-M9XD-PL4R"
        server.answers.duringSignIn = {
            model.change()
            await model.checkServer()
        }
        await model.pair()
        #expect(model.phase == .setup)
        #expect(model.step == .account)
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
        #expect(model.signInProblem == nil)
        #expect(!model.isSigningIn)
    }

    @Test("While a pairing waits, Pair is off and a second one sends nothing", .timeLimit(.minutes(1)))
    func secondPairWhileWaiting() async {
        let server = FakeServer()
        let model = await typingModel(server)
        server.answers.duringSignIn = {
            #expect(model.isSigningIn)
            #expect(!model.canPair)
            await model.pair()
            #expect(server.calls.pairings.count == 1)
        }
        await model.pair()
        #expect(server.calls.pairings.count == 1)
    }

    @Test("Pair is off before a checked server, for Password, until Type the code instead, and for a blank code or Device name", .timeLimit(.minutes(1)))
    func pairIsOffUntilReady() async {
        let server = FakeServer()
        let unchecked = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        unchecked.typeCode()
        unchecked.pairingCode = "7KQ2M9XDPL4R"
        #expect(!unchecked.canPair)
        let model = await checkedModel(server)
        model.pairingCode = "7KQ2M9XDPL4R"
        #expect(!model.canPair)
        await model.pair()
        model.signInMethod = .qrCode
        #expect(!model.canPair)
        await model.pair()
        model.typeCode()
        #expect(model.canPair)
        model.pairingCode = " \n"
        #expect(!model.canPair)
        model.pairingCode = "7KQ2M9XDPL4R"
        model.deviceName = "  "
        #expect(!model.canPair)
        await model.pair()
        model.deviceName = "Work iPhone"
        model.signInMethod = .password
        #expect(!model.canPair)
        await model.pair()
        #expect(server.calls.pairings.isEmpty)
    }

    @Test("Pair sends nothing while signed in or on Confirm pairing", .timeLimit(.minutes(1)))
    func pairOnlyOnSetup() async {
        let server = FakeServer()
        let model = await typingModel(server)
        for phase in [AppModel.Phase.signedIn(alex), confirming] {
            model.phase = phase
            await model.pair()
            #expect(model.phase == phase)
        }
        #expect(server.calls.pairings.isEmpty)
    }

    @Test("Choosing Password stops typing the code and empties it, and Type the code instead starts again", .timeLimit(.minutes(1)))
    func passwordResetsTyping() async {
        let model = await typingModel(FakeServer(), code: "7KQ2")
        await model.pair()
        #expect(model.isTypingCode)
        #expect(model.pairingCodeProblem != nil)
        model.signInMethod = .password
        #expect(!model.isTypingCode)
        #expect(model.pairingCode.isEmpty)
        #expect(model.pairingCodeProblem == nil)
        model.signInMethod = .qrCode
        #expect(!model.isTypingCode)
        model.typeCode()
        #expect(model.isTypingCode)
    }

    @Test("Change stops typing the code and empties it", .timeLimit(.minutes(1)))
    func changeResetsTyping() async {
        let model = await typingModel(FakeServer())
        model.change()
        #expect(!model.isTypingCode)
        #expect(model.pairingCode.isEmpty)
        #expect(model.pairingCodeProblem == nil)
    }

    @Test("A refusal of a typed code doesn't show under Password, or a password's under the code", .timeLimit(.minutes(1)))
    func refusalsStayWithTheirMethod() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongCode))
        let model = await typingModel(server)
        await model.pair()
        #expect(model.signInProblem != nil)
        model.signInMethod = .password
        #expect(model.signInProblem == nil)
        server.answers.signIn = .failure(APIError.unauthorized(wrongPassword))
        await model.signIn()
        #expect(model.signInProblem != nil)
        model.signInMethod = .qrCode
        model.typeCode()
        #expect(model.signInProblem == nil)
    }

    @Test("Submit signs in with Password and pairs while typing the code, and only when allowed", .timeLimit(.minutes(1)))
    func submitFollowsTheMethod() async {
        let server = FakeServer()
        let signingIn = await checkedModel(server)
        #expect(signingIn.canSubmit)
        await signingIn.submit()
        #expect(server.calls.signIns.count == 1)
        #expect(server.calls.pairings.isEmpty)

        let pairing = await typingModel(server)
        #expect(pairing.canSubmit)
        await pairing.submit()
        #expect(server.calls.pairings.count == 1)
        #expect(server.calls.signIns.count == 1)

        let blank = await typingModel(server, code: "")
        #expect(!blank.canSubmit)
    }

    private let exampleLink = URL(string: "pawlaroid://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R")!
    private let plainHTTPLink = URL(string: "pawlaroid://pair?server=http%3A%2F%2Fpi.lan%3A7875&code=7KQ2-M9XD-PL4R")!

    @Test("The example link opens Pairing details with its server and code, at card 1", .timeLimit(.minutes(1)))
    func exampleLinkOpensPairingDetails() async throws {
        let model = AppModel(sessionStore: FakeSessionStore())
        await model.open(exampleLink)
        let link = try #require(model.pairingLink)
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
        #expect(model.phase == .setup)
        #expect(model.linkProblem == nil)
    }

    @Test("A link that can't be used shows its problem on Setup until the address changes or a good link opens", .timeLimit(.minutes(1)))
    func badLinkShowsProblem() async {
        let model = AppModel(sessionStore: FakeSessionStore())
        await model.open(plainHTTPLink)
        #expect(model.linkProblem == .server(.plainHTTPNotLocal(host: "pi.lan")))
        #expect(model.pairingLink == nil)
        model.address = "pi"
        #expect(model.linkProblem == nil)

        await model.open(plainHTTPLink)
        await model.open(exampleLink)
        #expect(model.linkProblem == nil)
        await model.open(plainHTTPLink)
        #expect(model.pairingLink == nil)
        #expect(model.linkProblem != nil)
    }

    @Test("A check clears a link's problem", .timeLimit(.minutes(1)))
    func checkClearsLinkProblem() async {
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: FakeServer().makeClient(for:token:))
        await model.open(plainHTTPLink)
        await model.checkServer()
        #expect(model.linkProblem == nil)
    }

    @Test("Another URL changes nothing", .timeLimit(.minutes(1)), arguments: [
        "https://example.com/pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "pawlaroid://devices?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "otherapp://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
    ])
    func otherURLIgnored(url: String) async throws {
        let model = AppModel(sessionStore: FakeSessionStore())
        model.address = "pi.local"
        await model.open(try #require(URL(string: url)))
        #expect(model.pairingLink == nil)
        #expect(model.linkProblem == nil)
        #expect(model.address == "pi.local")
    }

    @Test("A link mid-setup replaces the checked server, password and typed code, and keeps the Device name", .timeLimit(.minutes(1)))
    func linkReplacesForm() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongCode))
        let model = await typingModel(server)
        model.deviceName = "Work iPhone"
        await model.pair()
        #expect(model.signInProblem != nil)
        await model.open(exampleLink)
        #expect(model.pairingLink != nil)
        #expect(model.signInProblem == nil)
        #expect(model.signInMethod == .password)
        #expect(model.username == "alex")
        #expect(model.checkedServer == nil)
        #expect(model.step == .server)
        #expect(model.address == "")
        #expect(model.password == "")
        #expect(model.pairingCode == "")
        #expect(!model.isTypingCode)
        #expect(model.deviceName == "Work iPhone")
    }

    @Test("A link while signed in asks first, for the same server too, and the newest link replaces the pending one", .timeLimit(.minutes(1)))
    func linkWhileSignedInAsks() async throws {
        let server = FakeServer()
        let model = signedInModel(server)
        await model.open(exampleLink)
        #expect(model.replacingLink?.server.origin == alex.origin)
        let stale = try #require(model.replacingLink)
        await model.open(newerLink)
        #expect(model.replacingLink?.server.origin == "http://192.168.1.21:7875")
        await model.replaceServer(stale)
        #expect(server.calls.signOut == 0)
        #expect(model.phase == .signedIn(alex))
        #expect(model.pairingLink == nil)
        #expect(server.calls.clients.isEmpty)
    }

    @Test("A link that can't be used while signed in shows its problem, drops a pending link and changes nothing", .timeLimit(.minutes(1)))
    func badLinkWhileSignedIn() async {
        let server = FakeServer()
        let store = FakeSessionStore(.success(alex))
        let model = signedInModel(server, store: store)
        await model.open(newerLink)
        await model.open(plainHTTPLink)
        #expect(model.linkProblem == .server(.plainHTTPNotLocal(host: "pi.lan")))
        #expect(model.replacingLink == nil)
        #expect(model.phase == .signedIn(alex))
        #expect(store.calls.deletes == 0)
        #expect(server.calls.clients.isEmpty)
        model.dismissLinkProblem()
        #expect(model.linkProblem == nil)
        await model.open(plainHTTPLink)
        await model.open(newerLink)
        #expect(model.linkProblem == nil)
        #expect(model.replacingLink != nil)
    }

    @Test("Cancel keeps the session and Signed in, drops the link, and Pair then does nothing", .timeLimit(.minutes(1)))
    func keepServerLeavesSession() async throws {
        let server = FakeServer()
        let store = FakeSessionStore(.success(alex))
        let model = signedInModel(server, store: store)
        await model.open(exampleLink)
        let link = try #require(model.replacingLink)
        model.keepServer()
        await model.replaceServer(link)
        #expect(model.replacingLink == nil)
        #expect(model.pairingLink == nil)
        #expect(model.phase == .signedIn(alex))
        #expect(store.calls.deletes == 0)
        #expect(server.calls.signOut == 0)
    }

    @Test("Pair signs out of the current server, deletes the session even when the call fails, and shows Pairing details for the link", .timeLimit(.minutes(1)), arguments: [
        .success(()), .failure(APIError.unreachable),
    ] as [Result<Void, any Error>])
    func replaceServerSignsOut(signOut: Result<Void, any Error>) async throws {
        let server = FakeServer()
        server.answers.signOut = signOut
        let store = FakeSessionStore(.success(alex))
        let model = signedInModel(server, store: store)
        await model.open(newerLink)
        let link = try #require(model.replacingLink)
        server.answers.duringSignOut = {
            #expect(store.calls.deletes == 1)
            #expect(model.pairingLink == link)
        }
        await model.replaceServer(link)
        #expect(server.calls.clients == [.init(origin: URL(string: alex.origin)!, token: alex.token)])
        #expect(server.calls.signOut == 1)
        #expect(store.calls.deletes == 1)
        #expect(model.phase == .setup)
        #expect(model.pairingLink == link)
        #expect(model.pairingLink?.server.origin == "http://192.168.1.21:7875")
        #expect(model.replacingLink == nil)
        model.cancelPairing()
        #expect(model.step == .server)
    }

    @Test("A session that ends while the alert shows takes the alert with it", .timeLimit(.minutes(1)), arguments: [true, false])
    func sessionEndsUnderAlert(isGood: Bool) async {
        let server = FakeServer()
        server.answers.me = .failure(APIError.unauthorized(nil))
        let model = signedInModel(server)
        server.answers.duringMe = { await model.open(isGood ? self.exampleLink : self.plainHTTPLink) }
        await model.checkSession()
        #expect(model.phase == .setup)
        #expect(model.replacingLink == nil)
        #expect(model.linkProblem == nil)
        #expect(model.pairingLink == nil)
    }

    @Test("Cancel on Pairing details goes back to Welcome", .timeLimit(.minutes(1)))
    func cancelGoesToWelcome() async {
        let model = AppModel(sessionStore: FakeSessionStore())
        await model.open(exampleLink)
        model.cancelPairing()
        #expect(model.pairingLink == nil)
        #expect(model.step == .server)
        #expect(!model.isSigningIn)
        #expect(!model.isChecking)
    }

    @Test("A link on Confirm pairing signs the unsaved session out, saves nothing and shows Pairing details", .timeLimit(.minutes(1)))
    func linkOnConfirmPairing() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = AppModel(sessionStore: store, makeClient: server.makeClient(for:token:))
        model.phase = confirming
        await model.open(exampleLink)
        #expect(server.calls.clients == [.init(origin: localOrigin, token: "new-token")])
        #expect(server.calls.signOut == 1)
        #expect(store.calls.saves.isEmpty)
        #expect(model.phase == .setup)
        #expect(model.pairingLink != nil)
    }

    @Test("A bad link on Confirm pairing is ignored", .timeLimit(.minutes(1)))
    func badLinkOnConfirmPairing() async {
        let server = FakeServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.phase = confirming
        await model.open(plainHTTPLink)
        #expect(model.phase == confirming)
        #expect(server.calls.signOut == 0)
    }

    @Test("A 201 that arrives after a link opened signs the new token out and keeps Pairing details", .timeLimit(.minutes(1)))
    func answerAfterLinkIsSignedOut() async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await checkedModel(server, store: store)
        server.answers.duringSignIn = { await model.open(self.exampleLink) }
        await model.signIn()
        #expect(model.phase == .setup)
        #expect(model.pairingLink != nil)
        #expect(!model.isSigningIn)
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
        #expect(server.calls.clients.last == .init(origin: localOrigin, token: "new-token"))
    }

    @Test("A check that answers after a link opened is dropped", .timeLimit(.minutes(1)))
    func checkAnswerAfterLinkIsDropped() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()
        let check = Task { await model.checkServer() }
        await infoWasCalled.next()
        await model.open(exampleLink)
        server.answer(with: pawlaroid)
        await check.value
        #expect(model.checkedServer == nil)
        #expect(model.pairingLink != nil)
    }

    @Test("A check in flight when a link opens stops spinning, and its late answer changes nothing", .timeLimit(.minutes(1)))
    func checkInFlightWhenLinkOpens() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()
        let check = Task { await model.checkServer() }
        await infoWasCalled.next()
        #expect(model.isChecking)
        await model.open(exampleLink)
        model.cancelPairing()
        #expect(!model.isChecking)
        model.address = "192.168.1.20:7875"
        #expect(model.canCheck)
        let newer = Task { await model.checkServer() }
        await infoWasCalled.next()
        server.answer(with: pawlaroid)
        await check.value
        #expect(model.checkedServer == nil)
        #expect(model.isChecking)
        server.answer(with: pawlaroid)
        await newer.value
        #expect(model.step == .account)
        #expect(!model.isChecking)
    }

    @Test("A bad link's problem goes away when the phase changes", .timeLimit(.minutes(1)))
    func linkProblemEndsWithPhase() async {
        let model = AppModel(sessionStore: FakeSessionStore())
        await model.open(plainHTTPLink)
        model.phase = .signedIn(alex)
        model.phase = .setup
        #expect(model.linkProblem == nil)
    }

    private let newerLink = URL(string: "pawlaroid://pair?server=http%3A%2F%2F192.168.1.21%3A7875&code=AAAA-BBBB-CCCC")!

    private func linkModel(_ server: FakeServer, store: FakeSessionStore = FakeSessionStore()) async -> AppModel {
        let model = AppModel(sessionStore: store, makeClient: server.makeClient(for:token:), installID: { installID })
        model.deviceName = "Work iPhone"
        await model.open(exampleLink)
        return model
    }

    @Test("Pair checks the link's server, then signs in with its code and the device body, and shows Confirm pairing with nothing saved", .timeLimit(.minutes(1)))
    func pairFromLink() async throws {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await linkModel(server, store: store)
        let link = try #require(model.pairingLink)
        server.answers.duringSignIn = { #expect(server.calls.info == 1) }
        await model.pair()
        #expect(server.calls.info == 1)
        #expect(server.calls.pairings == [.init(code: "7KQ2M9XDPL4R", device: pairedDevice)])
        #expect(server.calls.clients.map(\.origin) == [localOrigin])
        #expect(model.phase == .confirmPairing(.init(address: link.server, info: pawlaroid), newAnswer))
        #expect(model.pairingLink == nil)
        #expect(store.calls.saves.isEmpty)
        #expect(!model.isSigningIn)
    }

    @Test("A server that can't be reached or isn't a Pawlaroid shows in card 1 and no code is sent, until Cancel or a new link", .timeLimit(.minutes(1)), arguments: [
        (APIError.unreachable, AppModel.ServerProblem.unreachable(isLocal: true)), (APIError.notPawlaroid, .notPawlaroid),
    ] as [(any Error, AppModel.ServerProblem)])
    func pairFromLinkWithBadServer(error: any Error, problem: AppModel.ServerProblem) async {
        let server = FakeServer(.failure(error))
        let model = await linkModel(server)
        await model.pair()
        #expect(model.serverProblem == problem)
        #expect(server.calls.pairings.isEmpty)
        #expect(model.signInProblem == nil)
        #expect(model.phase == .setup)
        #expect(model.pairingLink != nil)
        #expect(!model.isSigningIn)
        await model.open(newerLink)
        #expect(model.serverProblem == nil)
        await model.pair()
        #expect(model.serverProblem != nil)
        model.cancelPairing()
        #expect(model.serverProblem == nil)
    }

    @Test("A 401 shows the server's message, signs nothing out and lets Pair try again", .timeLimit(.minutes(1)))
    func unauthorizedPairFromLink() async {
        let server = FakeServer()
        server.answers.signIn = .failure(APIError.unauthorized(wrongCode))
        let model = await linkModel(server)
        await model.pair()
        #expect(model.signInProblem == .unauthorized(wrongCode))
        #expect(model.serverProblem == nil)
        #expect(model.phase == .setup)
        #expect(model.pairingLink != nil)
        #expect(model.canPair)
        #expect(server.calls.signOut == 0)
        await model.open(newerLink)
        #expect(model.signInProblem == nil)
        await model.pair()
        #expect(model.signInProblem != nil)
        model.cancelPairing()
        #expect(model.signInProblem == nil)
    }

    @Test("Pair is off while the Device name is empty", .timeLimit(.minutes(1)))
    func pairFromLinkNeedsDeviceName() async {
        let server = FakeServer()
        let model = await linkModel(server)
        model.deviceName = "  "
        #expect(!model.canPair)
        await model.pair()
        #expect(server.calls.info == 0)
    }

    @Test("A 201 that arrives after Cancel, a newer link or a link that can't be used is signed out and shows nothing", .timeLimit(.minutes(1)), arguments: [
        "cancel", "newer", "bad",
    ])
    func lateAnswerAfterCancelOrNewerLink(interruption: String) async {
        let server = FakeServer()
        let store = FakeSessionStore()
        let model = await linkModel(server, store: store)
        server.answers.duringSignIn = {
            switch interruption {
            case "newer": await model.open(self.newerLink)
            case "bad": await model.open(self.plainHTTPLink)
            default: model.cancelPairing()
            }
        }
        await model.pair()
        #expect(model.phase == .setup)
        #expect((model.pairingLink != nil) == (interruption == "newer"))
        #expect(store.calls.saves.isEmpty)
        #expect(server.calls.signOut == 1)
        #expect(server.calls.clients.last == .init(origin: localOrigin, token: "new-token"))
        #expect(!model.isSigningIn)
    }

    @Test("An info answer that arrives after Cancel sends no code", .timeLimit(.minutes(1)))
    func lateInfoAfterCancel() async {
        let server = WaitingServer()
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: server.makeClient(for:token:), installID: { installID })
        await model.open(exampleLink)
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()
        let pairing = Task { await model.pair() }
        await infoWasCalled.next()
        #expect(model.isSigningIn)
        model.cancelPairing()
        server.answer(with: pawlaroid)
        await pairing.value
        #expect(model.phase == .setup)
        #expect(model.pairingLink == nil)
        #expect(!model.isSigningIn)
    }

    @Test("Don't back up after pairing from a link lands on Welcome, not Pairing details", .timeLimit(.minutes(1)))
    func declineAfterLinkPairingLandsOnWelcome() async {
        let server = FakeServer()
        let model = await linkModel(server)
        await model.pair()
        await model.decline()
        #expect(model.phase == .setup)
        #expect(model.pairingLink == nil)
        #expect(model.step == .server)
        #expect(server.calls.signOut == 1)
    }

    private func photoModel(_ reader: FakePhotoReader, checkingServer: Bool = true) async -> AppModel {
        let model = AppModel(sessionStore: FakeSessionStore(), makeClient: FakeServer().makeClient(for:token:), readPairLink: reader.read)
        guard checkingServer else { return model }
        model.address = "192.168.1.20:7875"
        await model.checkServer()
        model.signInMethod = .qrCode
        return model
    }

    @Test("A photo of the example link opens Pairing details with its server and code", .timeLimit(.minutes(1)))
    func photoOfLinkOpensPairingDetails() async throws {
        let model = await photoModel(FakePhotoReader())
        model.deviceName = "Work iPhone"
        await model.readPhoto(Data(exampleLink.absoluteString.utf8))
        let link = try #require(model.pairingLink)
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
        #expect(model.phase == .setup)
        #expect(model.step == .server)
        #expect(model.deviceName == "Work iPhone")
        #expect(model.unreadablePhoto == nil)
        #expect(model.linkProblem == nil)
    }

    @Test("A photo with no pairing link is kept to show, and a photo of a link replaces it", .timeLimit(.minutes(1)))
    func photoWithoutLink() async {
        let model = await photoModel(FakePhotoReader())
        await model.readPhoto(noQRCode)
        #expect(model.unreadablePhoto == noQRCode)
        #expect(model.pairingLink == nil)
        #expect(model.linkProblem == nil)
        #expect(model.step == .account)
        let other = Data("not a link either".utf8)
        await model.readPhoto(other)
        #expect(model.unreadablePhoto == other)
        await model.readPhoto(other)
        #expect(model.unreadablePhotoCount == 3)
    }

    @Test("A photo of a link that can't be used shows its problem, as an opened link does", .timeLimit(.minutes(1)))
    func photoOfBadLink() async {
        let model = await photoModel(FakePhotoReader())
        await model.readPhoto(noQRCode)
        await model.readPhoto(Data(plainHTTPLink.absoluteString.utf8))
        #expect(model.linkProblem == .server(.plainHTTPNotLocal(host: "pi.lan")))
        #expect(model.unreadablePhoto == nil)
        #expect(model.pairingLink == nil)
        await model.readPhoto(noQRCode)
        #expect(model.linkProblem == nil)
    }

    @Test("A link clears the photo and drops a read in flight, even with no server checked", .timeLimit(.minutes(1)))
    func linkWithNoServerChecked() async {
        let reader = FakePhotoReader()
        let model = await photoModel(reader, checkingServer: false)
        await model.readPhoto(noQRCode)
        await model.open(exampleLink)
        #expect(model.unreadablePhoto == nil)
        model.cancelPairing()
        reader.interruptFirstRead { await model.open(self.exampleLink) }
        await model.readPhoto(noQRCode)
        #expect(model.unreadablePhoto == nil)
        #expect(model.pairingLink?.server.origin == "http://192.168.1.20:7875")
    }

    @Test("A photo is ignored while signed in or on Confirm pairing", .timeLimit(.minutes(1)), arguments: [true, false])
    func photoIgnoredOffSetup(signedIn: Bool) async {
        let reader = FakePhotoReader()
        let model = AppModel(sessionStore: FakeSessionStore(), readPairLink: reader.read)
        model.phase = signedIn ? .signedIn(alex) : confirming
        await model.readPhoto(Data(exampleLink.absoluteString.utf8))
        await model.readPhoto(noQRCode)
        #expect(reader.reads.isEmpty)
        #expect(model.pairingLink == nil)
        #expect(model.unreadablePhoto == nil)
        #expect(model.phase == (signedIn ? .signedIn(alex) : confirming))
    }

    @Test("A photo that shows no code is cleared by the next photo, typing the code, a link, Change, Password or another phase", .timeLimit(.minutes(1)), arguments: [
        "link photo", "bad photo", "type the code", "link", "bad link", "change", "password", "phase",
    ])
    func unreadablePhotoIsCleared(by action: String) async {
        let model = await photoModel(FakePhotoReader())
        await model.readPhoto(noQRCode)
        #expect(model.unreadablePhoto != nil)
        switch action {
        case "link photo": await model.readPhoto(Data(exampleLink.absoluteString.utf8))
        case "bad photo": await model.readPhoto(Data(plainHTTPLink.absoluteString.utf8))
        case "type the code": model.typeCode()
        case "link": await model.open(exampleLink)
        case "bad link": await model.open(plainHTTPLink)
        case "change": model.change()
        case "password": model.signInMethod = .password
        default: model.phase = .signedIn(alex)
        }
        #expect(model.unreadablePhoto == nil)
    }

    @Test("A read that finishes after something else changed the page is dropped", .timeLimit(.minutes(1)), arguments: [
        "link", "bad link", "type the code", "change", "phase", "photo",
    ], [
        photoOfNewerLink, photoOfLinkWithoutCode, noQRCode,
    ])
    func staleRead(interruption: String, photo slow: Data) async {
        let reader = FakePhotoReader()
        let model = await photoModel(reader)
        reader.interruptFirstRead {
            switch interruption {
            case "link": await model.open(self.exampleLink)
            case "bad link": await model.open(self.plainHTTPLink)
            case "type the code": model.typeCode()
            case "change": model.change()
            case "phase": model.phase = .signedIn(alex)
            default: await model.readPhoto(photoOfNewerLink)
            }
        }
        await model.readPhoto(slow)
        #expect(model.unreadablePhoto == nil)
        switch interruption {
        case "link": #expect(model.pairingLink?.server.origin == "http://192.168.1.20:7875")
        case "photo": #expect(model.pairingLink?.server.origin == "http://192.168.1.21:7875")
        case "bad link": #expect(model.linkProblem == .server(.plainHTTPNotLocal(host: "pi.lan")))
        case "type the code": #expect(model.isTypingCode)
        case "change": #expect(model.step == .server)
        default: #expect(model.phase == .signedIn(alex))
        }
        if interruption != "link", interruption != "photo" { #expect(model.pairingLink == nil) }
        if interruption != "bad link" { #expect(model.linkProblem == nil) }
    }

    @Test("Each refusal's reason ends with what to do", arguments: [
        (PairLink.Refusal.server(.plainHTTPNotLocal(host: "pi.lan")), "It points at pi.lan over plain http, which only works for a local address. Set up https on the server, then make a new code on the Devices page."),
        (.server(.path), "Its server should be only an address, with no username, path, query or #. Make a new code on the Devices page."),
        (.server(.empty), "It has no server. Make a new code on the Devices page."),
        (.serverWithoutScheme, "Its server isn't an http:// or https:// address. Make a new code on the Devices page."),
        (.missingCode, "It has no pairing code. Make a new code on the Devices page."),
        (.invalidCode, "Its pairing code isn't 12 letters and numbers. Make a new code on the Devices page."),
    ])
    func refusalWording(refusal: PairLink.Refusal, message: String) {
        #expect(refusal.title == "This pairing link can't be used")
        #expect(refusal.message == message)
    }
}
