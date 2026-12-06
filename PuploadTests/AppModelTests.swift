import Foundation
import Synchronization
import Testing
@testable import Pupload

private let pupload = ServerInfo(version: "2026.11.3", setupNeeded: false)

private final class FakeServer: ServerAPI, Sendable {
    let answer: Result<ServerInfo, any Error>
    private let asked = Mutex<[URL]>([])
    private let infoCalls = Mutex(0)

    init(_ answer: Result<ServerInfo, any Error> = .success(pupload)) {
        self.answer = answer
    }

    var origins: [URL] { asked.withLock { $0 } }
    var infoCallCount: Int { infoCalls.withLock { $0 } }

    func makeClient(for origin: URL) -> any ServerAPI {
        asked.withLock { $0.append(origin) }
        return self
    }

    func info() async throws -> ServerInfo {
        infoCalls.withLock { $0 += 1 }
        return try answer.get()
    }
}

private final class WaitingServer: ServerAPI, Sendable {
    let infoWasCalled: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let asked = Mutex<[URL]>([])
    private let waiting = Mutex<CheckedContinuation<ServerInfo, any Error>?>(nil)

    init() {
        (infoWasCalled, signal) = AsyncStream.makeStream()
    }

    var origins: [URL] { asked.withLock { $0 } }

    func makeClient(for origin: URL) -> any ServerAPI {
        asked.withLock { $0.append(origin) }
        return self
    }

    func info() async throws -> ServerInfo {
        try await withCheckedThrowingContinuation { continuation in
            waiting.withLock { $0 = continuation }
            signal.yield()
        }
    }

    func answer(with info: ServerInfo) {
        let continuation = waiting.withLock { state in
            defer { state = nil }
            return state
        }
        continuation?.resume(returning: info)
    }
}

@MainActor
struct AppModelTests {
    private func model(using server: FakeServer, typing address: String = "192.168.1.20:7875") -> AppModel {
        let model = AppModel(makeClient: server.makeClient(for:))
        model.address = address
        return model
    }

    @Test("The typed address reaches the client as its origin, and info is asked once")
    func typedAddressBecomesOrigin() async {
        let server = FakeServer()
        await model(using: server).checkServer()
        #expect(server.origins == [URL(string: "http://192.168.1.20:7875")])
        #expect(server.infoCallCount == 1)
    }

    @Test("A Pupload's answer marks card 1 done with the address and version, and opens card 2")
    func puploadAnswerFinishesCardOne() async {
        let model = model(using: FakeServer())
        await model.checkServer()
        #expect(model.step == .account)
        #expect(model.checkedServer?.info == pupload)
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

    @Test("A failure, a server with no accounts and a refused address leave card 1 open", arguments: [
        ("an error", "192.168.1.20:7875", Result<ServerInfo, any Error>.failure(APIError.unreachable), 1),
        ("setupNeeded", "192.168.1.20:7875", .success(ServerInfo(version: "2026.11.3", setupNeeded: true)), 1),
        ("a refused address", "http://pi.lan", .success(pupload), 0),
    ])
    func failuresLeaveCardOneOpen(_: String, address: String, answer: Result<ServerInfo, any Error>, clientsMade: Int) async {
        let server = FakeServer(answer)
        let model = model(using: server, typing: address)
        await model.checkServer()
        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
        #expect(!model.isChecking)
        #expect(server.origins.count == clientsMade)
    }

    @Test("The help line follows what's typed", arguments: [
        ("", nil, false, "The address you open Pupload at in a browser."),
        ("   ", nil, false, "The address you open Pupload at in a browser."),
        ("http://pi.lan", nil, false, "The address you open Pupload at in a browser."),
        ("192.168.1.20:7875", "http://192.168.1.20:7875", true, "A local address, so Pupload will use http://192.168.1.20:7875"),
        ("pi.local:7875", "http://pi.local:7875", true, "A local address, so Pupload will use http://pi.local:7875"),
        ("http://192.168.1.20:7875", "http://192.168.1.20:7875", true, "A local address, so Pupload will use http://192.168.1.20:7875"),
        ("https://192.168.1.20:7875", "https://192.168.1.20:7875", false, "Pupload will use https://192.168.1.20:7875"),
        ("pupload.example.com", "https://pupload.example.com", false, "Pupload will use https://pupload.example.com"),
        ("192.168.1", "https://192.168.1", false, "Pupload will use https://192.168.1"),
    ] as [(String, String?, Bool, String)])
    func helpLine(typed: String, origin: String?, isLocal: Bool, text: String) {
        let model = AppModel()
        model.address = typed
        #expect(model.addressHelp == AppModel.AddressHelp(origin: origin, isLocal: isLocal))
        #expect(model.addressHelp.text == text)
    }

    @Test("A second check while the first is waiting does nothing", .timeLimit(.minutes(1)))
    func secondCheckWhileWaiting() async {
        let server = WaitingServer()
        let model = AppModel(makeClient: server.makeClient(for:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()

        let first = Task { await model.checkServer() }
        await infoWasCalled.next()
        #expect(model.isChecking)
        #expect(!model.canCheck)

        await model.checkServer()
        #expect(server.origins.count == 1)

        server.answer(with: pupload)
        await first.value
        #expect(model.step == .account)
        #expect(!model.isChecking)
    }

    @Test("An answer that arrives after the field changed is dropped", .timeLimit(.minutes(1)))
    func answerAfterFieldChanged() async {
        let server = WaitingServer()
        let model = AppModel(makeClient: server.makeClient(for:))
        model.address = "192.168.1.20:7875"
        var infoWasCalled = server.infoWasCalled.makeAsyncIterator()

        let check = Task { await model.checkServer() }
        await infoWasCalled.next()
        model.address = "192.168.1.21:7875"
        server.answer(with: pupload)
        await check.value

        #expect(model.step == .server)
        #expect(model.checkedServer == nil)
        #expect(!model.isChecking)
        #expect(model.address == "192.168.1.21:7875")
    }
}
