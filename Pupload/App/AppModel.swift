import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    enum Phase {
        case setup
    }

    enum Step: Int {
        case server = 1, account
    }

    struct CheckedServer: Equatable {
        let address: ServerAddress
        let info: ServerInfo

        var shownAddress: String {
            address.origin.replacing(/^https?:\/\//, with: "")
        }
    }

    struct AddressHelp: Equatable {
        var origin: String?
        var isLocal = false

        var lead: String {
            guard origin != nil else { return "The address you open Pupload at in a browser." }
            return isLocal ? "A local address, so Pupload will use " : "Pupload will use "
        }

        var text: String { lead + (origin ?? "") }
    }

    var phase = Phase.setup
    var address = ""
    private(set) var isChecking = false
    private(set) var checkedServer: CheckedServer?

    private let makeClient: @Sendable (URL) -> any ServerAPI

    init(makeClient: @escaping @Sendable (URL) -> any ServerAPI = { APIClient(origin: $0) }) {
        self.makeClient = makeClient
    }

    var step: Step {
        checkedServer == nil ? .server : .account
    }

    var canCheck: Bool {
        step == .server && !isChecking && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var addressHelp: AddressHelp {
        guard let server = try? ServerAddress(address) else { return AddressHelp() }
        return AddressHelp(origin: server.origin, isLocal: server.origin.hasPrefix("http://"))
    }

    func checkServer() async {
        guard !isChecking else { return }
        let typed = address
        guard let server = try? ServerAddress(typed) else { return }
        guard let origin = URL(string: server.origin) else {
            preconditionFailure("ServerAddress made the origin \(server.origin), which isn't a URL. Fix ServerAddress to refuse it.")
        }
        isChecking = true
        defer { isChecking = false }
        guard let info = try? await makeClient(origin).info(), !info.setupNeeded, typed == address else { return }
        checkedServer = CheckedServer(address: server, info: info)
    }

    func change() {
        checkedServer = nil
    }
}
