import Testing
@testable import Pupload

struct ServerAddressTests {
    private func origin(_ typed: String) throws -> String {
        try ServerAddress(typed).origin
    }

    private func refusal(_ typed: String) -> ServerAddress.Refusal? {
        do {
            _ = try ServerAddress(typed)
            return nil
        } catch {
            return error
        }
    }

    @Test("http:// is added for a local host", arguments: [
        ("192.168.1.20:7875", "http://192.168.1.20:7875"),
        ("pi.local:7875", "http://pi.local:7875"),
        ("pi:7875", "http://pi:7875"),
        ("pi.local", "http://pi.local"),
    ])
    func httpForLocal(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("https:// is added for a host that isn't local", arguments: [
        ("pupload.example.com", "https://pupload.example.com"),
        ("pupload.example.com:8443", "https://pupload.example.com:8443"),
        ("pi.lan", "https://pi.lan"),
    ])
    func httpsForOthers(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("A port is kept, and none is added")
    func portKept() throws {
        #expect(try origin("pi.local:9000") == "http://pi.local:9000")
        #expect(try origin("pi.local") == "http://pi.local")
    }

    @Test("Spaces around the address are dropped")
    func spacesDropped() throws {
        #expect(try origin("  pi.local:7875 \n") == "http://pi.local:7875")
    }

    @Test("A trailing slash is dropped", arguments: ["pi.local:7875/", "http://pi.local:7875/", "pupload.example.com/"])
    func trailingSlashDropped(typed: String) throws {
        #expect(!(try origin(typed)).hasSuffix("/"))
    }

    @Test("The host and scheme are lowercased, and the port kept")
    func lowercased() throws {
        #expect(try origin("PI.LOCAL:7875") == "http://pi.local:7875")
        #expect(try origin("HTTP://Pi.Local") == "http://pi.local")
        #expect(try origin("HTTPS://Pupload.Example.com") == "https://pupload.example.com")
    }

    @Test("A typed https:// is kept, for a local host too")
    func typedHTTPSKept() throws {
        #expect(try origin("https://pi.local:7875") == "https://pi.local:7875")
        #expect(try origin("https://192.168.1.20:7875/") == "https://192.168.1.20:7875")
    }

    @Test("A typed http:// is kept for a local host")
    func typedHTTPKept() throws {
        #expect(try origin("http://192.168.1.20:7875") == "http://192.168.1.20:7875")
    }

    @Test("An IPv6 address keeps its brackets and port")
    func ipv6() throws {
        #expect(try origin("[fd00::1]:7875") == "http://[fd00::1]:7875")
        #expect(try origin("https://[FD00::1]") == "https://[fd00::1]")
        #expect(try origin("[2001:db8::1]:7875") == "https://[2001:db8::1]:7875")
    }

    @Test("Plain http to a host that isn't local is refused", arguments: [
        "http://pi.lan", "http://pupload.example.com:7875", "http://[2001:db8::1]",
    ])
    func plainHTTPRefused(typed: String) {
        #expect(refusal(typed) == .plainHTTPNotLocal)
    }

    @Test("A path is refused", arguments: ["pi.local:7875/api", "http://pi.local/a/", "pupload.example.com//"])
    func pathRefused(typed: String) {
        #expect(refusal(typed) == .path)
    }

    @Test("A query is refused", arguments: ["pi.local:7875?x=1", "pi.local:7875/?x=1", "pi.local?"])
    func queryRefused(typed: String) {
        #expect(refusal(typed) == .query)
    }

    @Test("A fragment is refused")
    func fragmentRefused() {
        #expect(refusal("pi.local:7875#top") == .fragment)
    }

    @Test("A user name, with or without a password, is refused", arguments: [
        "alex@pi.local:7875", "alex:secret@pi.local:7875", "https://alex@pupload.example.com",
    ])
    func userRefused(typed: String) {
        #expect(refusal(typed) == .userInfo)
    }

    @Test("Another scheme is refused", arguments: ["ftp://pi.local", "pupload://pi.local:7875", "ws://pi.local"])
    func otherSchemeRefused(typed: String) {
        #expect(refusal(typed) == .unsupportedScheme)
    }

    @Test("Nothing typed is refused", arguments: ["", "   ", "\n"])
    func emptyRefused(typed: String) {
        #expect(refusal(typed) == .empty)
    }

    @Test("An address with no readable host or port is refused", arguments: [
        "http://", "https:///x", "pi.local:abc", "pi.local:0", "pi.local:65536", "pi .local", "fd00::1:7875",
    ])
    func invalidRefused(typed: String) {
        #expect(refusal(typed) == .invalid)
    }
}
