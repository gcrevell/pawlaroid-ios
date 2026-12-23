import Foundation

protocol ServerAPI: Sendable {
    func info() async throws -> ServerInfo
    func me() async throws -> User
    func signIn(username: String, password: String, device: DeviceBody) async throws -> SignInAnswer
    func signIn(pairingCode: PairingCode, device: DeviceBody) async throws -> SignInAnswer
    func signOut() async throws
}

struct APIClient: ServerAPI {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    static let fullListSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 10 * 60
        return URLSession(configuration: configuration)
    }()

    let origin: URL
    let token: String?
    let session: URLSession
    let fullListSession: URLSession
    let timeZone: TimeZone

    init(
        origin: URL, token: String? = nil, session: URLSession = APIClient.session,
        fullListSession: URLSession = APIClient.fullListSession, timeZone: TimeZone = .autoupdatingCurrent
    ) {
        self.origin = origin
        self.token = token
        self.session = session
        self.fullListSession = fullListSession
        self.timeZone = timeZone
    }

    func info() async throws -> ServerInfo {
        do {
            return try await send("api/v1/info")
        } catch let error as CancellationError {
            throw error
        } catch APIError.unreachable {
            throw APIError.unreachable
        } catch {
            throw APIError.notPawlaroid
        }
    }

    func signIn(username: String, password: String, device: DeviceBody) async throws -> SignInAnswer {
        struct Body: Encodable { let username: String, password: String, device: DeviceBody }
        return try await send("api/v1/sessions", method: "POST", body: Body(username: username, password: password, device: device))
    }

    func signIn(pairingCode: PairingCode, device: DeviceBody) async throws -> SignInAnswer {
        struct Body: Encodable { let pairingCode: String, device: DeviceBody }
        return try await send("api/v1/sessions", method: "POST", body: Body(pairingCode: pairingCode.value, device: device))
    }

    func me() async throws -> User {
        struct Answer: Decodable { let user: User }
        let answer: Answer = try await send("api/v1/me")
        return answer.user
    }

    func signOut() async throws {
        let _: EmptyResponse = try await send("api/v1/sessions/current", method: "DELETE")
    }

    func send<Response: Decodable>(
        _ path: String, method: String = "GET", body: (any Encodable)? = nil, over session: URLSession? = nil
    ) async throws -> Response {
        var request = URLRequest(url: origin.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            do {
                request.httpBody = try encoder.encode(body)
            } catch {
                preconditionFailure("\(type(of: body)) can't be encoded as JSON: \(error)")
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await load(request, over: session ?? self.session)
        switch status {
        case 200..<300:
            if status == 204, let empty = EmptyResponse() as? Response { return empty }
            do {
                return try decoder.decode(Response.self, from: data)
            } catch {
                throw APIError.notPawlaroid
            }
        default: throw refusal(status: status, data: data)
        }
    }

    private var encoder: JSONEncoder {
        let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, includingFractionalSeconds: true, timeZone: timeZone)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            // The style cuts off after milliseconds, so half of one makes it round.
            try container.encode(date.addingTimeInterval(0.0005).formatted(style))
        }
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try Date(decoder.singleValueContainer().decode(String.self), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        return decoder
    }

    private static let answersThatAreNotHTTP: Set<URLError.Code> = [
        .badServerResponse, .cannotParseResponse, .httpTooManyRedirects, .redirectToNonExistentLocation,
    ]

    private func load(_ request: URLRequest, over session: URLSession) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw APIError.notPawlaroid }
            return (data, response.statusCode)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw Self.answersThatAreNotHTTP.contains(error.code) ? APIError.notPawlaroid : APIError.unreachable
        }
    }

    private func refusal(status: Int, data: Data) -> APIError {
        struct Body: Decodable { let error: String?, code: String? }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        let trimmed = body?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed?.isEmpty == false ? trimmed : nil
        return switch status {
        case 401: .unauthorized(text)
        case 429: .rateLimited(text)
        case 400..<500: .rejected(text, status: status, code: body?.code)
        default: .server(text, status: status, code: body?.code)
        }
    }
}
