import PhotosUI
import SatelliteNebula
import SwiftUI

struct PhotoAccessCard: View {
    let problem: PhotoAccess.Problem
    @Environment(\.openURL) private var openURL
    @State private var pickerPresenter = UIViewController()

    var body: some View {
        Card(problem.title, systemImage: systemImage, tint: tint) {
            VStack(alignment: .leading, spacing: 14) {
                Text(problem.message).font(.subheadline).foregroundStyle(Color.textSecondary)
                if problem != .restricted {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { buttons }
                        VStack(spacing: 8) { buttons }
                    }
                    .multilineTextAlignment(.center)
                }
            }
        }
        .background(PickerPresenter(controller: pickerPresenter))
    }

    @ViewBuilder private var buttons: some View {
        if problem == .limited {
            Button("Choose more") { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: pickerPresenter) }
                .buttonStyle(.grayCapsule)
        }
        Button("Open Settings") {
            if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
        }
        .buttonStyle(.grayCapsule)
    }

    private var systemImage: String {
        switch problem {
        case .limited: "photo.on.rectangle"
        case .off: "exclamationmark.triangle"
        case .restricted: "lock"
        }
    }

    private var tint: Color {
        problem == .limited ? .accentColor : .stateWarning
    }
}

private struct PickerPresenter: UIViewControllerRepresentable {
    let controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

#Preview {
    VStack(spacing: 12) {
        PhotoAccessCard(problem: .limited)
        PhotoAccessCard(problem: .off)
        PhotoAccessCard(problem: .restricted)
    }
    .padding(16)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color.surfacePage)
}
