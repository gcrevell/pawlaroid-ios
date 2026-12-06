import SwiftUI

struct DeviceCard: View {
    let deviceName: String

    var body: some View {
        StepCard(step: 3, title: "This \(deviceName)", aside: "Its name", status: .dimmed) {}
    }
}
