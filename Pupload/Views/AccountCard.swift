import SwiftUI

struct AccountCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        StepCard(step: 2, title: "Account", aside: "Password or QR code", status: model.step == .account ? .open : .dimmed) {}
    }
}
