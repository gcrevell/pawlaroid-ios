import Foundation
import Testing
@testable import Pupload

struct PairLinkTests {
    private func parse(_ text: String) throws -> PairLink? {
        try PairLink(text)
    }

    private func refusal(_ text: String) -> PairLink.Refusal? {
        do {
            _ = try PairLink(text)
            return nil
        } catch {
            return error
        }
    }

    @Test("The example link gives its server and code")
    func exampleLink() throws {
        let link = try #require(try parse("pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R"))
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.server.isLocal)
        #expect(link.code.value == "7KQ2M9XDPL4R")
    }

    @Test("A URL is read the same as its text")
    func fromURL() throws {
        let url = try #require(URL(string: "pupload://pair?server=https%3A%2F%2Fpupload.example.com&code=7KQ2-M9XD-PL4R"))
        let link = try #require(try PairLink(url))
        #expect(link.server.origin == "https://pupload.example.com")
    }

    @Test("The server's own https link is read, and the default port stays out", arguments: [
        "pupload://pair?server=https%3A%2F%2Fpupload.example.com&code=7KQ2-M9XD-PL4R",
        "pupload://pair?server=https%3A%2F%2Fpupload.example.com%3A443&code=7KQ2-M9XD-PL4R",
        "pupload://pair?server=https%3A%2F%2Fpupload.example.com%2F&code=7KQ2-M9XD-PL4R",
    ])
    func httpsLink(text: String) throws {
        let link = try #require(try parse(text))
        #expect(link.server.origin == "https://pupload.example.com")
        #expect(!link.server.isLocal)
    }

    @Test("Spaces or a newline around the link, and a slash after pair, are allowed", arguments: [
        "  pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R\n",
        "pupload://pair/?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
    ])
    func lenientForms(text: String) throws {
        let link = try #require(try parse(text))
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
    }

    @Test("The first server and the first code are the ones read")
    func firstItemWins() throws {
        let link = try #require(try parse("pupload://pair?server=http%3A%2F%2Fpi.local%3A7875&server=https%3A%2F%2Fpupload.example.com&code=7KQ2-M9XD-PL4R"))
        #expect(link.server.origin == "http://pi.local:7875")
        #expect(refusal("pupload://pair?server=http%3A%2F%2Fpi.local%3A7875&code=BAD&code=7KQ2-M9XD-PL4R") == .invalidCode)
    }

    @Test("The scheme and host are read in any case, and the query in any order")
    func caseAndOrder() throws {
        let link = try #require(try parse("PUPLOAD://Pair?code=7kq2m9xdpl4r&server=http%3A%2F%2Fpi.local%3A7875"))
        #expect(link.server.origin == "http://pi.local:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
    }

    @Test("Another scheme or host is not a pairing link", arguments: [
        "https://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "pupload://devices?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "pupload://?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "pupload:pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "https://pupload.example.com",
        "7KQ2-M9XD-PL4R",
        "",
        "not a url",
    ])
    func ignored(text: String) throws {
        #expect(try parse(text) == nil)
    }

    @Test("A server with a path is refused", arguments: [
        "pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875%2Fpupload&code=7KQ2-M9XD-PL4R",
        "pupload://pair?server=https%3A%2F%2Fpupload.example.com%2Fpupload%2F&code=7KQ2-M9XD-PL4R",
    ])
    func serverWithPath(text: String) {
        #expect(refusal(text) == .server(.path))
    }

    @Test("Plain http to a public address is refused, with the host")
    func plainHTTPToPublicIP() {
        let text = "pupload://pair?server=http%3A%2F%2F8.8.8.8%3A7875&code=7KQ2-M9XD-PL4R"
        #expect(refusal(text) == .server(.plainHTTPNotLocal(host: "8.8.8.8")))
    }

    @Test("Plain http to a public name or an IPv6 loopback is refused", arguments: [
        ("pupload://pair?server=http%3A%2F%2Fpupload.example.com%3A8080&code=7KQ2-M9XD-PL4R", "pupload.example.com"),
        ("pupload://pair?server=http%3A%2F%2F%5B%3A%3A1%5D%3A7875&code=7KQ2-M9XD-PL4R", "[::1]"),
    ])
    func plainHTTPNotLocal(text: String, host: String) {
        #expect(refusal(text) == .server(.plainHTTPNotLocal(host: host)))
    }

    @Test("Plain http to a unique local IPv6 address is read")
    func plainHTTPToIPv6() throws {
        let link = try #require(try parse("pupload://pair?server=http%3A%2F%2F%5Bfd00%3A%3A1%5D%3A7875&code=7KQ2-M9XD-PL4R"))
        #expect(link.server.origin == "http://[fd00::1]:7875")
    }

    @Test("A bad server is refused with ServerAddress's reason", arguments: [
        ("pupload://pair?server=ftp%3A%2F%2Fpi.local&code=7KQ2-M9XD-PL4R", ServerAddress.Refusal.unsupportedScheme),
        ("pupload://pair?server=http%3A%2F%2F&code=7KQ2-M9XD-PL4R", .invalid),
        ("pupload://pair?server=&code=7KQ2-M9XD-PL4R", .empty),
        ("pupload://pair?code=7KQ2-M9XD-PL4R", .empty),
        ("pupload://pair?server=http%3A%2F%2Fa%20b%3A7875&code=7KQ2-M9XD-PL4R", .invalid),
        ("pupload://pair?server=http%3A%2F%2Fpi.local%3Fx%3D1&code=7KQ2-M9XD-PL4R", .query),
        ("pupload://pair?server=http%3A%2F%2Fme%40pi.local&code=7KQ2-M9XD-PL4R", .userInfo),
    ])
    func badServer(text: String, expected: ServerAddress.Refusal) {
        #expect(refusal(text) == .server(expected))
    }

    @Test("A server without http:// or https:// is refused", arguments: [
        "pupload://pair?server=192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R",
        "pupload://pair?server=pupload.example.com&code=7KQ2-M9XD-PL4R",
    ])
    func serverWithoutScheme(text: String) {
        #expect(refusal(text) == .serverWithoutScheme)
    }

    @Test("A missing or empty code is refused", arguments: [
        "pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875",
        "pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=",
    ])
    func missingCode(text: String) {
        #expect(refusal(text) == .missingCode)
    }

    @Test("A malformed code is refused", arguments: [
        "7KQ2-M9XD-PL4",
        "7KQ2-M9XD-PL4R-X",
        "0KQ2-M9XD-PL4R",
    ])
    func malformedCode(code: String) {
        let text = "pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=" + code
        #expect(refusal(text) == .invalidCode)
    }

    @Test("A code with a percent-encoded & or # can't add to the link", arguments: [
        "A%26server%3Dx%23y%20z",
        "7KQ2-M9XD-PL4R%26server%3Dhttps%3A%2F%2Fevil.example.com",
    ])
    func encodedCodeStaysInCode(code: String) {
        let text = "pupload://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=" + code
        #expect(refusal(text) == .invalidCode)
    }

    @Test("A bad server is reported before a bad code")
    func serverFirst() {
        #expect(refusal("pupload://pair?server=http%3A%2F%2F8.8.8.8&code=x") == .server(.plainHTTPNotLocal(host: "8.8.8.8")))
    }
}
