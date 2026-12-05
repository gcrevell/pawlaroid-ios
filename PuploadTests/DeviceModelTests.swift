import Testing
@testable import Pupload

struct DeviceModelTests {
    @Test("The model identifier has the shape of an iPhone or iPad identifier, not the Mac's CPU name")
    func identifierShape() {
        let identifier = DeviceModel.identifier
        #expect(identifier.wholeMatch(of: /(iPhone|iPad)\d+,\d+/) != nil)
        #expect(identifier != "arm64" && identifier != "x86_64")
    }

    @Test("The model identifier fits the server's 1 to 64 characters")
    func identifierLength() {
        #expect((1...64).contains(DeviceModel.identifier.count))
    }

    @MainActor
    @Test("The default name is iPhone or iPad, matching the model identifier")
    func defaultName() {
        let name = DeviceModel.defaultName
        #expect(["iPhone", "iPad"].contains(name))
        #expect(DeviceModel.identifier.hasPrefix(name))
    }
}
