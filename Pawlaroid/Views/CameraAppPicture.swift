import CoreImage.CIFilterBuiltins
import SatelliteNebula
import SwiftUI

/// A still of the Camera app showing "Open in Pawlaroid" under the Devices page's QR code. It's a
/// picture of another app, so it stays dark and the same size whatever the appearance and text size.
struct CameraAppPicture: View {
    private static let qrCode: Image = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("This is a picture of a QR code. Scan the one on Pawlaroid's Devices page.".utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else {
            preconditionFailure("Core Image didn't draw the QR code. Check the message given to CIQRCodeGenerator.")
        }
        return Image(decorative: image, scale: 1)
    }()

    var body: some View {
        ZStack { desk; scene }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 150, maxHeight: 150)
        .overlay(alignment: .topLeading) { tag.padding(10) }
        .clipShape(.rect(cornerRadius: 18))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The Camera app showing Open in Pawlaroid under the QR code")
        .accessibilityAddTraits(.isImage)
    }

    private var desk: some View {
        ZStack {
            LinearGradient(
                stops: [.init(color: swatch(0x2A2723), location: 0), .init(color: swatch(0x1E1B17), location: 0.55),
                        .init(color: swatch(0x3B2F24), location: 0.56), .init(color: swatch(0x2C231B), location: 1)],
                startPoint: .top, endPoint: .bottom)
            glow(swatch(0xFFD6A0).opacity(0.32), x: 0.78, y: 0.08, xRadius: 0.42, yRadius: 0.28)
            glow(swatch(0x7A5C3C).opacity(0.55), x: 0.2, y: 1, xRadius: 0.49, yRadius: 0.35)
        }
        .padding(-40)
        .blur(radius: 6)
        .background(swatch(0x17140F))
    }

    private func glow(_ color: Color, x: Double, y: Double, xRadius: Double, yRadius: Double) -> some View {
        EllipticalGradient(colors: [color, .clear], center: .init(x: x, y: y), endRadiusFraction: xRadius)
            .scaleEffect(x: 1, y: yRadius / xRadius, anchor: .init(x: x, y: y))
    }

    private var scene: some View {
        ZStack {
            laptop.position(x: 188, y: 66)
            chip.position(x: 252, y: 127)
        }
        .frame(width: 376, height: 150)
    }

    private var laptop: some View {
        page
            .padding(7)
            .background(swatch(0x0D0D0F), in: .rect(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                    .fill(LinearGradient(colors: [swatch(0x8F9095), swatch(0x5C5D62)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 378, height: 14)
                    .offset(y: 16)
            }
            .shadow(color: .black.opacity(0.6), radius: 30, y: 30)
            .scaleEffect(0.82)
            .rotationEffect(.degrees(-3))
            .rotation3DEffect(.degrees(9), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
    }

    private var page: some View {
        ZStack(alignment: .topLeading) {
            swatch(0x1C1C1F)
            swatch(0x252529).frame(height: 18)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(0..<8) { row in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(swatch(row.isMultiple(of: 2) ? 0x5E5E68 : 0x3A3A41))
                        .frame(width: row.isMultiple(of: 2) ? 105 : 150, height: 6)
                }
            }
            .padding(.leading, 14).padding(.top, 34)
            popover.frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 14).padding(.top, 28)
        }
        .frame(width: 316, height: 200, alignment: .topLeading)
        .colorMultiply(Color(white: 0.96))
        .clipShape(.rect(cornerRadius: 7))
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 0) {
            Self.qrCode.resizable().interpolation(.none).aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 5))
            bar.padding(.top, 8)
            bar.frame(width: 67.2, alignment: .leading).padding(.top, 5)
        }
        .padding(10)
        .frame(width: 132, height: 172, alignment: .top)
        .background(swatch(0x252529), in: .rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(swatch(0x3A3A41), lineWidth: 1) }
    }

    private var bar: some View {
        RoundedRectangle(cornerRadius: 3).fill(swatch(0x5E5E68)).frame(height: 5)
    }

    private var chip: some View {
        HStack(spacing: 6) {
            PawlaroidMark(size: 18).background(.black, in: .rect(cornerRadius: 18 * 15 / 52))
            Text("Open in Pawlaroid")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.black)
        .padding(.init(top: 4, leading: 5, bottom: 4, trailing: 12))
        .background { Capsule().fill(swatch(0xFFCB36)).shadow(color: .black.opacity(0.34), radius: 6, y: 4) }
    }

    private var tag: some View {
        HStack(spacing: 5) {
            Image(systemName: "camera").imageScale(.small)
            Text("Camera app")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.init(top: 4, leading: 8, bottom: 4, trailing: 10))
        .background(Color.surfacePanel.opacity(0.62), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.13), lineWidth: 1) }
    }

    private func swatch(_ hex: UInt32) -> Color { Color(light: hex, dark: hex) }
}

#Preview {
    CameraAppPicture().padding(32)
}
