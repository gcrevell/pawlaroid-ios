import Foundation
import Testing
@testable import Pawlaroid

@Suite(.serialized)
struct SavedSessionTests {
    let sessionKeychain = Keychain(service: "com.pawlaroid.Pawlaroid.tests.session", account: "session")
    let installIDKeychain = Keychain(service: "com.pawlaroid.Pawlaroid.tests.session", account: "installId")
    let session = SavedSession(
        origin: "http://192.168.1.20:7875",
        token: "abc123",
        username: "alex",
        deviceId: 7,
        deviceName: "Alex's iPhone"
    )

    @Test("The app's session item is not its install ID item")
    func itemOfItsOwn() {
        #expect(SavedSession.keychain != InstallID().keychain)
    }

    @Test("A saved session is read back whole")
    func savedAndReadBack() throws {
        try clearItems()
        defer { try? clearItems() }

        try session.save(to: sessionKeychain)

        #expect(try SavedSession.read(from: sessionKeychain) == session)
    }

    @Test("Saving again replaces the session")
    func savingReplaces() throws {
        try clearItems()
        defer { try? clearItems() }
        let other = SavedSession(origin: "https://pawlaroid.example.com", token: "xyz", username: "sam", deviceId: 8, deviceName: "Sam's iPad")

        try session.save(to: sessionKeychain)
        try other.save(to: sessionKeychain)

        #expect(try SavedSession.read(from: sessionKeychain) == other)
    }

    @Test("Deleting the session removes all of it and leaves the install ID alone")
    func deletedWholeKeepingInstallID() throws {
        try clearItems()
        defer { try? clearItems() }
        let installID = try InstallID(keychain: installIDKeychain).read()
        try session.save(to: sessionKeychain)

        try SavedSession.delete(from: sessionKeychain)

        #expect(try sessionKeychain.read() == nil)
        #expect(try SavedSession.read(from: sessionKeychain) == nil)
        #expect(try InstallID(keychain: installIDKeychain).read() == installID)
        #expect(try installIDKeychain.read() == Data(installID.utf8))
    }

    @Test("Nothing is read when there is no item, and deleting then is not an error")
    func noItem() throws {
        try clearItems()

        #expect(try SavedSession.read(from: sessionKeychain) == nil)
        try SavedSession.delete(from: sessionKeychain)
    }

    @Test("An item that doesn't decode reads as nothing")
    func undecodableItem() throws {
        try clearItems()
        defer { try? clearItems() }
        try sessionKeychain.write(Data("not json".utf8))

        #expect(try SavedSession.read(from: sessionKeychain) == nil)
    }

    private func clearItems() throws {
        try sessionKeychain.delete()
        try installIDKeychain.delete()
    }
}
