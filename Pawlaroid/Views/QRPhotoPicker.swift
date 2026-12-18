import PhotosUI
import SatelliteNebula
import SwiftUI

struct QRPhotoPicker: View {
    let title: String

    @Environment(AppModel.self) private var model
    @State private var picked: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $picked, matching: .images) {
            Label(title, systemImage: "photo").font(.headline).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
        .tint(.accentPrimaryDeep)
        .task(id: picked) {
            guard let item = picked else { return }
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            await model.readPhoto(data ?? Data())
            if picked == item { picked = nil }
        }
    }
}
