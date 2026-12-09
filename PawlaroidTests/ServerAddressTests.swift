import Testing
@testable import Pawlaroid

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
        ("pawlaroid.example.com", "https://pawlaroid.example.com"),
        ("pawlaroid.example.com:8443", "https://pawlaroid.example.com:8443"),
        ("pi.lan", "https://pi.lan"),
    ])
    func httpsForOthers(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("A port from 1 to 65535 is kept, and none is added", arguments: [
        ("pi.local:1", "http://pi.local:1"),
        ("pi.local:65535", "http://pi.local:65535"),
        ("pi.local:9000", "http://pi.local:9000"),
        ("pi.local", "http://pi.local"),
    ])
    func portKept(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("The scheme's default port is dropped, and any other port kept", arguments: [
        ("https://pawlaroid.example.com:443", "https://pawlaroid.example.com"),
        ("http://pi.local:80", "http://pi.local"),
        ("https://pawlaroid.example.com:80", "https://pawlaroid.example.com:80"),
        ("http://pi.local:443", "http://pi.local:443"),
    ])
    func defaultPortDropped(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("Spaces around the address are dropped")
    func spacesDropped() throws {
        #expect(try origin("  pi.local:7875 \n") == "http://pi.local:7875")
    }

    @Test("A trailing slash is dropped", arguments: [
        ("pi.local:7875/", "http://pi.local:7875"),
        ("http://pi.local:7875/", "http://pi.local:7875"),
        ("pawlaroid.example.com/", "https://pawlaroid.example.com"),
    ])
    func trailingSlashDropped(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("The host and scheme are lowercased, and the port kept")
    func lowercased() throws {
        #expect(try origin("PI.LOCAL:7875") == "http://pi.local:7875")
        #expect(try origin("HTTP://Pi.Local") == "http://pi.local")
        #expect(try origin("HTTPS://Pawlaroid.Example.com") == "https://pawlaroid.example.com")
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

    @Test("A punycode host is kept as typed, in lowercase", arguments: [
        ("xn--bcher-kva.example", "https://xn--bcher-kva.example"),
        ("https://XN--BCHER-KVA.example:8443/", "https://xn--bcher-kva.example:8443"),
    ])
    func punycodeHost(typed: String, expected: String) throws {
        #expect(try origin(typed) == expected)
    }

    @Test("An IPv6 address keeps its brackets and port")
    func ipv6() throws {
        #expect(try origin("[fd12::1]:7875") == "http://[fd12::1]:7875")
        #expect(try origin("https://[FD00::1]") == "https://[fd00::1]")
        #expect(try origin("[2001:db8::1]:7875") == "https://[2001:db8::1]:7875")
    }

    @Test("Plain http to a host that isn't local is refused, naming the host", arguments: [
        ("http://pi.lan", "pi.lan"),
        ("http://pawlaroid.example.com:7875", "pawlaroid.example.com"),
        ("http://[2001:db8::1]", "[2001:db8::1]"),
        ("http://010.0.0.1", "010.0.0.1"),
    ])
    func plainHTTPRefused(typed: String, host: String) {
        #expect(refusal(typed) == .plainHTTPNotLocal(host: host))
    }

    @Test("A local host is marked local, and others are not")
    func isLocal() throws {
        #expect(try ServerAddress("pi.local:7875").isLocal)
        #expect(try !ServerAddress("pawlaroid.example.com").isLocal)
    }

    @Test("A path is refused", arguments: ["pi.local:7875/api", "http://pi.local/a/", "pawlaroid.example.com//"])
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
        "alex@pi.local:7875", "alex:secret@pi.local:7875", "https://alex@pawlaroid.example.com",
    ])
    func userRefused(typed: String) {
        #expect(refusal(typed) == .userInfo)
    }

    @Test("Another scheme is refused", arguments: ["ftp://pi.local", "pawlaroid://pi.local:7875", "ws://pi.local"])
    func otherSchemeRefused(typed: String) {
        #expect(refusal(typed) == .unsupportedScheme)
    }

    @Test("Nothing typed is refused", arguments: ["", "   ", "\n"])
    func emptyRefused(typed: String) {
        #expect(refusal(typed) == .empty)
    }

    @Test("An address with a bad host or port is refused", arguments: [
        "http://", "https:///x", "pi.local:abc", "pi.local:0", "pi.local:65536", "pi.local:99999999999999999999", "pi .local", "fd00::1:7875",
        "evil.com%2F.local", "pi.local%40evil.com", "pi.local%23x", "[fe80::1%25en0]:7875", "héllo.local", "bücher.example:8443", "pi_1.local",
        "[134744072]", "[2130706433]:7875", "http://[134744072]", "[127.0.0.1]", "[1]", "[abc]",
    ])
    func invalidRefused(typed: String) {
        #expect(refusal(typed) == .invalid)
    }
}
