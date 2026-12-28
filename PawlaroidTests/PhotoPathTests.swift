import Testing
@testable import Pawlaroid

struct PhotoPathTests {
    private static let characters = "Use only the variables below, letters, numbers, spaces and . _ - /. It can't start with / or contain two dots in a row."
    private static let names = "Each folder and file name needs more than dots and spaces, so the path can't have // or end with /."
    private static let incoming = "The path can't start with the folder .incoming, which Pawlaroid uses itself."
    private static let length = "The path can't be longer than 200 characters."

    @Test("A path can use the known variables and plain text", arguments: [
        "{USER_ID}/{YYYY}/{MM}/{FILENAME}",
        "{USER_ID}-{USER_NAME}/{YYYY}",
        "Family photos/{ASSET_ID}",
        "{USER_ID}/{YYYY}/{MM}/{DD}/{FILENAME}",
        "My_photos-2026.backup/{FILENAME}",
        ".hidden/{FILENAME}",
        "photos/{FILENAME} ",
        "Photos Inc./{FILENAME}",
        "{USER_ID}/.incoming/{FILENAME}",
        ".incoming",
        String(repeating: "a", count: 200),
    ])
    func allowed(path: String) {
        #expect(PhotoPath(path).problem == nil)
    }

    @Test("Variables, braces, characters, a leading / and two dots are checked", arguments: [
        "",
        "/{USER_ID}/{FILENAME}",
        "{USER_ID}/../{FILENAME}",
        "a..b/{FILENAME}",
        "{USER_ID}/{YEAR}",
        "{userid}/{FILENAME}",
        "{USER_ID/{FILENAME}",
        "{USER_ID}}/{FILENAME}",
        "}{USER_ID}",
        "{USER_ID}:{FILENAME}",
        "{USER_ID}\\{FILENAME}",
        "/",
        "a/{FILENAME}\n",
        "\n",
        "a\n/{FILENAME}",
        "a\r/{FILENAME}",
        "a\r\n/{FILENAME}",
        "a\t/{FILENAME}",
        "a\u{a0}b/{FILENAME}",
        "{USER_ID}\u{2028}/{FILENAME}",
        "Caf\u{e9}/{FILENAME}",
        "Cafe\u{301}/{FILENAME}",
        "Ф/{FILENAME}",
        "写真/{FILENAME}",
        "\u{1d7d8}/{FILENAME}",
        "\u{ff21}/{FILENAME}",
        "\u{212a}/{FILENAME}",
        "a\u{200b}b/{FILENAME}",
        "{FILENAME}\u{301}",
    ])
    func refusedText(path: String) {
        #expect(PhotoPath(path).problem == Self.characters)
    }

    @Test("Names that would break on disk are refused", arguments: [
        "{USER_ID}//{FILENAME}",
        "{USER_ID}/{FILENAME}/",
        ".",
        " ",
        "   ",
        "./{FILENAME}",
        "{USER_ID}/ /{FILENAME}",
        "{USER_ID}/. /{FILENAME}",
        "{USER_ID}/{FILENAME}/ ",
    ])
    func refusedNames(path: String) {
        #expect(PhotoPath(path).problem == Self.names)
    }

    @Test("The folder for unfinished uploads is refused", arguments: [
        ".incoming/{FILENAME}",
        ".Incoming/{FILENAME}",
        ".INCOMING/{USER_ID}/{FILENAME}",
        ".incoming./{FILENAME}",
        ".incoming /{FILENAME}",
    ])
    func refusedIncoming(path: String) {
        #expect(PhotoPath(path).problem == Self.incoming)
    }

    @Test("A path over 200 characters is refused")
    func tooLong() {
        #expect(PhotoPath(String(repeating: "a", count: 201)).problem == Self.length)
    }

    @Test("The example fills in each variable")
    func example() {
        let every = PhotoPath.variables.map(\.value).joined(separator: " ")
        #expect(PhotoPath(every).example == "/photos/1 alex 2026 12 06 IMG_1234 5821.HEIC")
        #expect(PhotoPath("{USER_ID}/{YYYY}/{MM}/{FILENAME}").example == "/photos/1/2026/12/IMG_1234.HEIC")
        #expect(PhotoPath("Photos Inc./{FILENAME}").example == "/photos/Photos Inc/IMG_1234.HEIC")
        #expect(PhotoPath("photos/{FILENAME} ").example == "/photos/photos/IMG_1234.HEIC")
    }

    @Test("A path splits into variables and typed text")
    func parts() {
        let parts = PhotoPath("My {USER_ID}{MM}/{YEAR}{").parts
        #expect(parts.map(\.text) == ["My ", "{USER_ID}", "{MM}", "/", "{YEAR}", "{"])
        #expect(parts.map(\.variable?.name) == [nil, "User ID", "Month taken", nil, nil, nil])
        #expect(PhotoPath("").parts.isEmpty)
    }

    @Test("A path without the account's ID or name warns about shared folders", arguments: [
        "{YYYY}/{FILENAME}", "USER_ID/{FILENAME}", "{user_id}/{FILENAME}",
    ])
    func shared(path: String) {
        #expect(PhotoPath(path).warning == "Everyone's photos will share the same folders. Add {USER_ID} or {USER_NAME} to keep each account's apart.")
    }

    @Test("Either of them keeps folders apart", arguments: ["{USER_ID}/{FILENAME}", "{YYYY}/{USER_NAME}"])
    func apart(path: String) {
        #expect(PhotoPath(path).warning == nil)
    }
}
