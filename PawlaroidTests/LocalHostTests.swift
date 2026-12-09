import Testing
@testable import Pawlaroid

struct LocalHostTests {
    @Test("An IPv4 address inside a local range is local", arguments: [
        "10.0.0.0", "10.255.255.255",
        "172.16.0.0", "172.31.255.255",
        "192.168.0.0", "192.168.255.255",
        "169.254.0.0", "169.254.255.255",
    ])
    func ipv4InsideARange(host: String) {
        #expect(LocalHost.isLocal(host))
    }

    @Test("An IPv4 address just outside a local range is not local", arguments: [
        "9.255.255.255", "11.0.0.0",
        "172.15.255.255", "172.32.0.0",
        "192.167.255.255", "192.169.0.0",
        "169.253.255.255", "169.255.0.0",
    ])
    func ipv4OutsideARange(host: String) {
        #expect(!LocalHost.isLocal(host))
    }

    @Test("An IPv6 address in fc00::/7 or fe80::/10 is local, with or without brackets", arguments: [
        "fc00::", "fc00::1", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
        "fe80::", "fe80::1", "fe80::1%en0", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
    ])
    func ipv6InsideARange(host: String) {
        #expect(LocalHost.isLocal(host))
        #expect(LocalHost.isLocal("[\(host)]"))
    }

    @Test("An IPv6 address outside fc00::/7 and fe80::/10 is not local, with or without brackets", arguments: [
        "fbff:ffff:ffff:ffff:ffff:ffff:ffff:ffff", "fe00::", "fec0::", "::1", "2001:db8::1",
    ])
    func ipv6OutsideARange(host: String) {
        #expect(!LocalHost.isLocal(host))
        #expect(!LocalHost.isLocal("[\(host)]"))
    }

    @Test("Tailscale's 100.64.0.0/10 is not local")
    func tailscaleAddress() {
        #expect(!LocalHost.isLocal("100.64.0.1"))
    }

    @Test("A host that ends in a number is local only as a plain dotted quad", arguments: [
        "010.0.0.1", "192.168.01.20", "10.0.0.256", "10.1", "167772161", "134744072", "0xa.1", "0x0a.0.0.1", "10.0.0.0x1",
    ])
    func numberNotADottedQuad(host: String) {
        #expect(!LocalHost.isLocal(host))
    }

    @Test("A name with a number in it is still a name", arguments: ["pi4.local", "pi4", "cafe", "10.0.0.1.local"])
    func nameWithANumber(host: String) {
        #expect(LocalHost.isLocal(host))
    }

    @Test("A public IPv4 address is not local", arguments: ["8.8.8.8", "203.0.113.5"])
    func publicIPv4(host: String) {
        #expect(!LocalHost.isLocal(host))
    }

    @Test("A .local name is local, in any case and with a trailing dot", arguments: [
        "pi.local", "PI.LOCAL.", "Pi.Local",
    ])
    func dotLocalName(host: String) {
        #expect(LocalHost.isLocal(host))
    }

    @Test("A name with no dots is local", arguments: ["pawlaroid", "Pawlaroid."])
    func nameWithNoDots(host: String) {
        #expect(LocalHost.isLocal(host))
    }

    @Test("A name with dots that doesn't end in .local is not local", arguments: [
        "pi.lan", "pawlaroid.example.com", "pi.local.example.com", "a.pilocal",
    ])
    func otherDomainName(host: String) {
        #expect(!LocalHost.isLocal(host))
    }
}
