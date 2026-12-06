import SwiftUI

struct AccountCard: View {
    var body: some View {
        StepCard(step: 2, title: "Account", aside: "Password or QR code", status: .dimmed) {}
    }
}
