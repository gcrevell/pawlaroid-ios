import Testing
@testable import Pawlaroid

struct PairingCodeTests {
    @Test("A code in capitals with dashes is kept as 12 characters")
    func serverForm() throws {
        let code = try #require(PairingCode("7KQ2-M9XD-PL4R"))
        #expect(code.value == "7KQ2M9XDPL4R")
    }

    @Test("Lowercase, dashes and spaces are normalized", arguments: [
        "7kq2-m9xd-pl4r",
        "7kq2 m9xd pl4r",
        "7KQ2M9XDPL4R",
        "  7kq2 - M9XD_pl4r \n",
        "7KQ2.M9XD/PL4R",
    ])
    func normalized(text: String) throws {
        let code = try #require(PairingCode(text))
        #expect(code.value == "7KQ2M9XDPL4R")
    }

    @Test("A code with 0, 1, I or O is refused", arguments: ["0", "1", "I", "O", "i", "o"])
    func lookAlikesRefused(character: String) {
        #expect(PairingCode("7KQ2-M9XD-PL4" + character) == nil)
        #expect(PairingCode(character + "KQ2-M9XD-PL4R") == nil)
    }

    @Test("A code with 11 or 13 characters is refused", arguments: [
        "7KQ2-M9XD-PL4",
        "7KQ2-M9XD-PL4RA",
        "",
        "----",
    ])
    func wrongLength(text: String) {
        #expect(PairingCode(text) == nil)
    }

    @Test("Letters and digits outside A to Z and 0 to 9 are dropped, as the server drops them", arguments: [
        "7KQ2-M9XD-PL4R\u{FF17}",
        "7KQ2-M9XD-PL4R\u{E9}",
        "7KQ2-M9XD-PL4R\u{661}",
    ])
    func nonASCIIDropped(text: String) throws {
        let code = try #require(PairingCode(text))
        #expect(code.value == "7KQ2M9XDPL4R")
    }

    @Test("Each character is uppercased before filtering, as the server does it", arguments: [
        ("7KQ2-M9XD-PL\u{DF}", "7KQ2M9XDPLSS"),
        ("7KQ2-M9XD-PL4e\u{301}", "7KQ2M9XDPL4E"),
    ])
    func uppercasedFirst(text: String, value: String) throws {
        let code = try #require(PairingCode(text))
        #expect(code.value == value)
    }

    @Test("A full-width digit does not stand in for an ASCII one")
    func fullWidthDigitRefused() {
        #expect(PairingCode("\u{FF17}KQ2-M9XD-PL4") == nil)
    }

    @Test("A code shows as three groups of four")
    func display() throws {
        let code = try #require(PairingCode("7kq2m9xdpl4r"))
        #expect(code.display == "7KQ2-M9XD-PL4R")
    }

    @Test("Every character of the alphabet is accepted", arguments: [
        "2345-6789-ABCD",
        "EFGH-JKLM-NPQR",
        "STUV-WXYZ-2345",
    ])
    func wholeAlphabet(text: String) {
        #expect(PairingCode(text)?.display == text)
    }
}
