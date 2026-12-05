import Foundation

struct APIClient: Sendable {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    let origin: URL
    let token: String?
    let session: URLSession

    init(origin: URL, token: String? = nil, session: URLSession = APIClient.session) {
        self.origin = origin
        self.token = token
        self.session = session
    }

    func info() async throws -> ServerInfo {
        do {
            return try await send("api/v1/info")
        } catch let error as CancellationError {
            throw error
        } catch APIError.unreachable {
            throw APIError.unreachable
        } catch {
            throw APIError.notPupload
        }
    }

    func send<Response: Decodable>(_ path: String, method: String = "GET", body: (any Encodable)? = nil) async throws -> Response {
        var request = URLRequest(url: origin.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await load(request)
        switch status {
        case 200..<300:
            do {
                return try JSONDecoder().decode(Response.self, from: data)
            } catch {
                throw APIError.notPupload
            }
        case 401: throw APIError.unauthorized(serverMessage(in: data))
        case 429: throw APIError.rateLimited(serverMessage(in: data))
        case 400..<500: throw APIError.rejected(serverMessage(in: data))
        case 500..<600: throw APIError.server(serverMessage(in: data))
        default: throw APIError.notPupload
        }
    }

    private static let answersThatAreNotHTTP: Set<URLError.Code> = [
        .badServerResponse, .cannotParseResponse, .zeroByteResource, .httpTooManyRedirects,
        .redirectToNonExistentLocation, .cannotDecodeRawData, .cannotDecodeContentData,
    ]

    private func load(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw APIError.notPupload }
            return (data, response.statusCode)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw Self.answersThatAreNotHTTP.contains(error.code) ? APIError.notPupload : APIError.unreachable
        }
    }

    private func serverMessage(in data: Data) -> String? {
        struct Body: Decodable { let error: String }
        let text = (try? JSONDecoder().decode(Body.self, from: data))?.error.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}
