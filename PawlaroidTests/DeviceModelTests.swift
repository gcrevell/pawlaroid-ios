import Testing
@testable import Pawlaroid

struct DeviceModelTests {
    @Test("The model identifier has the shape of an iPhone or iPad identifier, not the Mac's CPU name")
    func identifierShape() {
        let identifier = DeviceModel.identifier
        #expect(identifier.wholeMatch(of: /(iPhone|iPad)\d+,\d+/) != nil)
        #expect(identifier != "arm64" && identifier != "x86_64")
    }

    @MainActor
    @Test("The default name is iPhone or iPad, matching the model identifier")
    func defaultName() {
        let name = DeviceModel.defaultName
        #expect(["iPhone", "iPad"].contains(name))
        #expect(DeviceModel.identifier.hasPrefix(name))
    }
}
