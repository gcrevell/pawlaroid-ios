import Foundation
import os
import Testing
@testable import Pawlaroid

struct APIClientTests {
    private let infoJSON = #"{"version":"2026.11.3","setupNeeded":false,"publicUrl":null}"#

    @Test("A client sends its token as a bearer header, and no header without one")
    func sendsTheBearerToken() async throws {
        let stub = StubServer(status: 200, body: infoJSON)
        let _: ServerInfo = try await stub.client(token: "abc123").send("api/v1/me")
        let _: ServerInfo = try await stub.client().send("api/v1/me")
        #expect(stub.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer abc123", nil])
    }

    @Test("A body is sent as JSON with no Origin header")
    func sendsABodyAsJSON() async throws {
        let stub = StubServer(status: 200, body: infoJSON)
        let _: ServerInfo = try await stub.client().send("api/v1/info", method: "POST", body: ServerInfo(version: "1", setupNeeded: true))
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Origin") == nil)
        let sent = try #require(stub.bodies.first ?? nil)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: sent) == ServerInfo(version: "1", setupNeeded: true))
    }

    @Test("info asks GET /api/v1/info and ignores fields it doesn't know")
    func infoReadsTheServer() async throws {
        let stub = StubServer(status: 200, body: #"{"version":"2026.11.3","setupNeeded":true,"publicUrl":"https://pawlaroid.example.com"}"#)
        #expect(try await stub.client().info() == ServerInfo(version: "2026.11.3", setupNeeded: true))
        #expect(stub.requests.first?.httpMethod == "GET")
        #expect(stub.requests.first?.url?.path() == "/api/v1/info")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("A server that sends no setupNeeded counts as set up")
    func setupNeededDefaultsToFalse() async throws {
        let stub = StubServer(status: 200, body: #"{"version":"2026.11.3"}"#)
        #expect(try await stub.client().info() == ServerInfo(version: "2026.11.3", setupNeeded: false))
    }

    @Test("A 204 with no body succeeds as an EmptyResponse")
    func a204Succeeds() async throws {
        let stub = StubServer(status: 204, body: "")
        let _: EmptyResponse = try await stub.client(token: "abc123").send("api/v1/sessions/current", method: "DELETE")
        #expect(stub.requests.first?.httpMethod == "DELETE")
    }

    private let device = DeviceBody(installId: "123E4567-E89B-12D3-A456-426614174000", name: "Alex’s iPhone", model: "iPhone16,2")
    private let deviceJSON: NSDictionary = ["installId": "123E4567-E89B-12D3-A456-426614174000", "name": "Alex’s iPhone", "model": "iPhone16,2"]
    private let answerJSON = #"{"user":{"id":1,"username":"alex","isAdmin":true,"createdAt":"2026-11-02T09:14:00.000Z"},"token":"9mJxExampleToken","device":{"id":4,"name":"Alex’s iPhone"}}"#
    private let alex = User(id: 1, username: "alex", isAdmin: true, createdAt: "2026-11-02T09:14:00.000Z")

    private func sentJSON(_ stub: StubServer) throws -> NSDictionary {
        let sent = try #require(stub.bodies.first ?? nil)
        return try #require(JSONSerialization.jsonObject(with: sent) as? NSDictionary)
    }

    @Test("signIn with a username posts the username, password and device, and reads the token answer")
    func signInWithAPassword() async throws {
        let stub = StubServer(status: 201, body: answerJSON)
        let answer = try await stub.client().signIn(username: "alex", password: "a long passphrase", device: device)
        #expect(answer == SignInAnswer(user: alex, token: "9mJxExampleToken", device: .init(id: 4, name: "Alex’s iPhone")))
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/sessions")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Origin") == nil)
        #expect(try sentJSON(stub) == ["username": "alex", "password": "a long passphrase", "device": deviceJSON])
    }

    @Test("signIn with a pairing code posts its 12 characters and the device")
    func signInWithAPairingCode() async throws {
        let stub = StubServer(status: 201, body: answerJSON)
        let code = try #require(PairingCode("7kq2-m9xd-pl4r"))
        let answer = try await stub.client().signIn(pairingCode: code, device: device)
        #expect(answer.token == "9mJxExampleToken")
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/sessions")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Origin") == nil)
        #expect(try sentJSON(stub) == ["pairingCode": "7KQ2M9XDPL4R", "device": deviceJSON])
    }

    @Test("me asks GET /api/v1/me with the token and unwraps the user")
    func meReadsTheUser() async throws {
        let stub = StubServer(status: 200, body: #"{"user":{"id":1,"username":"alex","isAdmin":true,"createdAt":"2026-11-02T09:14:00.000Z"}}"#)
        #expect(try await stub.client(token: "abc123").me() == alex)
        #expect(stub.requests.first?.httpMethod == "GET")
        #expect(stub.requests.first?.url?.path() == "/api/v1/me")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
    }

    @Test("settings asks GET /api/v1/settings with the token")
    func settingsReadsTheSettings() async throws {
        let stub = StubServer(status: 200, body: #"{"settings":[]}"#)
        #expect(try await stub.client(token: "abc123").settings() == BackupSettings(sections: []))
        #expect(stub.requests.first?.httpMethod == "GET")
        #expect(stub.requests.first?.url?.path() == "/api/v1/settings")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
    }

    @Test("save sends PUT /api/v1/settings with only that setting, and reads the settings from the answer", arguments: [
        (SettingKey.videos, SettingValue.bool(false)),
        (.fullSyncDays, .number(1)),
        (.edits, .text("edit")),
    ])
    func saveSendsOneSetting(key: SettingKey, value: SettingValue) async throws {
        let stub = StubServer(status: 200, body: #"{"settings":[]}"#)
        #expect(try await stub.client(token: "abc123").save(value, for: key) == BackupSettings(sections: []))
        #expect(stub.requests.first?.httpMethod == "PUT")
        #expect(stub.requests.first?.url?.path() == "/api/v1/settings")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
        let sent = try #require(stub.bodies.first ?? nil)
        let body = try JSONDecoder().decode([String: [[String: SettingValue]]].self, from: sent)
        #expect(body == ["settings": [["key": .text(key.rawValue), "value": value]]])
    }

    @Test("signOut sends DELETE /api/v1/sessions/current with the token and accepts the 204")
    func signOutDeletesTheSession() async throws {
        let stub = StubServer(status: 204, body: "")
        try await stub.client(token: "abc123").signOut()
        #expect(stub.requests.first?.httpMethod == "DELETE")
        #expect(stub.requests.first?.url?.path() == "/api/v1/sessions/current")
        #expect(stub.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
        #expect((stub.bodies.first ?? nil) == nil)
    }

    @Test("A 4xx or 5xx becomes its error, with the server's error text as the message and its code", arguments: [
        (400, #"{"error":"The body should be a JSON object."}"#, APIError.rejected("The body should be a JSON object.", status: 400)),
        (401, #"{"error":"That username or password is wrong."}"#, .unauthorized("That username or password is wrong.")),
        (429, #"{"error":"Too many failed sign-ins. Try again in 15 minutes."}"#, .rateLimited("Too many failed sign-ins. Try again in 15 minutes.")),
        (500, #"{"error":"Something broke."}"#, .server("Something broke.", status: 500)),
        (403, #"{"error":"Pawlaroid only accepts this from its own pages."}"#, .rejected("Pawlaroid only accepts this from its own pages.", status: 403)),
        (409, #"{"error":"Pawlaroid already has an account. Sign in instead."}"#, .rejected("Pawlaroid already has an account. Sign in instead.", status: 409)),
        (400, #"{"error":"  Check the name.\n"}"#, .rejected("Check the name.", status: 400)),
        (400, #"{"error":"  "}"#, .rejected(nil, status: 400)),
        (404, #"{"error":"There's no such photo.","code":"asset_not_found"}"#, .rejected("There's no such photo.", status: 404, code: "asset_not_found")),
        (507, #"{"error":"The server is out of space.","code":"not_enough_space"}"#, .server("The server is out of space.", status: 507, code: "not_enough_space")),
        (404, "not found", .rejected(nil, status: 404)),
        (500, #"{"error":""}"#, .server(nil, status: 500)),
        (503, "", .server(nil, status: 503)),
        (304, "", .server(nil, status: 304)),
    ])
    func statusBecomesAnError(status: Int, body: String, expected: APIError) async {
        let stub = StubServer(status: status, body: body)
        await #expect(throws: expected) { let _: ServerInfo = try await stub.client().send("api/v1/me") }
    }

    @Test("The server's text is the message as it is, and a missing one gets a default")
    func messages() {
        #expect(APIError.rateLimited("Try again in 15 minutes.").message == "Try again in 15 minutes.")
        #expect(APIError.server(nil, status: 500).message == "The server ran into a problem. Try again in a moment.")
    }

    @Test("A 200 that isn't JSON is notPawlaroid")
    func aWebPageIsNotPawlaroid() async {
        let stub = StubServer(status: 200, body: "<html>Welcome to my router</html>")
        await #expect(throws: APIError.notPawlaroid) { let _: ServerInfo = try await stub.client().send("api/v1/me") }
        await #expect(throws: APIError.notPawlaroid) { try await stub.client().info() }
    }

    @Test("info treats anything but a 200 with a version as notPawlaroid", arguments: [
        (404, "not found"), (500, #"{"error":"Something broke."}"#), (401, #"{"error":"Sign in first."}"#),
        (304, ""), (200, #"{"setupNeeded":false}"#), (200, #"{"version":3,"setupNeeded":false}"#),
    ])
    func infoNeedsAVersion(status: Int, body: String) async {
        let stub = StubServer(status: status, body: body)
        await #expect(throws: APIError.notPawlaroid) { try await stub.client().info() }
    }

    @Test("A connection that fails is unreachable", arguments: [
        URLError.Code.cannotConnectToHost, .timedOut, .notConnectedToInternet, .cannotFindHost,
        .networkConnectionLost, .secureConnectionFailed, .serverCertificateUntrusted,
    ])
    func aFailedConnectionIsUnreachable(code: URLError.Code) async {
        let stub = StubServer(failing: code)
        await #expect(throws: APIError.unreachable) { try await stub.client().info() }
        await #expect(throws: APIError.unreachable) { let _: ServerInfo = try await stub.client().send("api/v1/me") }
    }

    @Test("An answer that isn't HTTP is notPawlaroid, and a canceled request is not an APIError")
    func otherFailures() async {
        await #expect(throws: APIError.notPawlaroid) { try await StubServer(failing: .badServerResponse).client().info() }
        await #expect(throws: CancellationError.self) { try await StubServer(failing: .cancelled).client().info() }
    }
}

final class StubServer: Sendable {
    static let all = OSAllocatedUnfairLock(initialState: [String: StubServer]())

    let id = UUID().uuidString
    let status: Int
    let answers: [Data]
    let failure: URLError.Code?
    let redirect: URL?
    let hangs: Bool
    private let seen = OSAllocatedUnfairLock(initialState: [(request: URLRequest, body: Data?)]())

    init(
        status: Int = 0, body: String = "", laterBodies: [String] = [], failing failure: URLError.Code? = nil,
        redirectingTo redirect: URL? = nil, hanging hangs: Bool = false
    ) {
        self.status = status
        answers = ([body] + laterBodies).map { Data($0.utf8) }
        self.failure = failure
        self.redirect = redirect
        self.hangs = hangs
        Self.all.withLock { $0[id] = self }
    }

    var requests: [URLRequest] { seen.withLock { $0.map(\.request) } }
    var answer: Data { answers[min(requests.count, answers.count) - 1] }
    var bodies: [Data?] { seen.withLock { $0.map(\.body) } }

    func record(_ request: URLRequest) {
        let sent = request.httpBodyStream.map(Self.read)
        seen.withLock { $0.append((request, sent)) }
    }

    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 4096)
        stream.open()
        while case let count = stream.read(&bytes, maxLength: bytes.count), count > 0 { data.append(bytes, count: count) }
        stream.close()
        return data
    }

    var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [StubProtocol.header: id]
        return configuration
    }

    func client(token: String? = nil, timeZone: TimeZone = .gmt) -> APIClient {
        let session = URLSession(configuration: configuration)
        return APIClient(
            origin: URL(string: "http://192.168.1.20:7875")!, token: token, session: session, fullListSession: session, timeZone: timeZone)
    }
}

private final class StubProtocol: URLProtocol {
    static let header = "X-Stub-ID"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.header), let stub = StubServer.all.withLock({ $0[id] }) else {
            return client!.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        }
        stub.record(request)
        if stub.hangs { return }
        if let failure = stub.failure {
            return client!.urlProtocol(self, didFailWithError: URLError(failure))
        }
        let response = HTTPURLResponse(url: stub.redirect ?? request.url!, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: [:])!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: stub.answer)
        client!.urlProtocolDidFinishLoading(self)
    }
}
