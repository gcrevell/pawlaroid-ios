import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
import UIKit
@testable import Pawlaroid

private let exampleLink = "pawlaroid://pair?server=http%3A%2F%2F192.168.1.20%3A7875&code=7KQ2-M9XD-PL4R"
private let plainHTTPLink = "pawlaroid://pair?server=http%3A%2F%2Fpi.lan&code=7KQ2-M9XD-PL4R"

#if targetEnvironment(simulator)
private let isSimulator = true
#else
private let isSimulator = false
#endif

struct QRCodePayloadTests {
    @Test("The example link is found, with its server and code")
    func exampleLinkFound() throws {
        let link = try #require(try QRCodeReader.pairLink(in: [exampleLink]))
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
    }

    @Test("Another URL, or no payload at all, gives nothing", arguments: [["https://pawlaroid.example.com"], []])
    func notPairingLinks(payloads: [String]) throws {
        #expect(try QRCodeReader.pairLink(in: payloads) == nil)
    }

    @Test("A pairing link that can't be used throws its reason")
    func unusableLink() {
        #expect(throws: PairLink.Refusal.server(.plainHTTPNotLocal(host: "pi.lan"))) {
            try QRCodeReader.pairLink(in: [plainHTTPLink])
        }
    }

    @Test("A usable link wins over an unusable one before it")
    func usableLinkAfterUnusableOne() throws {
        let link = try #require(try QRCodeReader.pairLink(in: [plainHTTPLink, exampleLink]))
        #expect(link.server.origin == "http://192.168.1.20:7875")
    }

    @Test("The first refusal is the one thrown")
    func firstRefusalWins() {
        #expect(throws: PairLink.Refusal.server(.empty)) {
            try QRCodeReader.pairLink(in: ["pawlaroid://pair?code=7KQ2-M9XD-PL4R", plainHTTPLink])
        }
    }
}

@Suite("QRCodeReader on images", .disabled(if: isSimulator, "Vision can't create its barcode detector in the simulator"))
struct QRCodeReaderTests {
    private let reader = QRCodeReader()

    /// A PNG of each text's QR code at 8 pixels per module, side by side and top-aligned on a white background with 40 pixel margins.
    private func png(of texts: String...) throws -> Data {
        let scale: CGFloat = 8
        let margin: CGFloat = 40
        let context = CIContext()
        let codes = try texts.map { text in
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(text.utf8)
            filter.correctionLevel = "M"
            let image = try #require(filter.outputImage).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return UIImage(cgImage: try #require(context.createCGImage(image, from: image.extent)))
        }
        let width = codes.reduce(margin) { $0 + $1.size.width + margin }
        let height = (codes.map(\.size.height).max() ?? 0) + margin * 2
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var x = margin
            for code in codes {
                code.draw(at: CGPoint(x: x, y: margin))
                x += code.size.width + margin
            }
        }
        return try #require(image.pngData())
    }

    @Test("The example link is found, with its server and code")
    func exampleLinkInPhoto() async throws {
        let link = try #require(try await reader.pairLink(in: png(of: exampleLink)))
        #expect(link.server.origin == "http://192.168.1.20:7875")
        #expect(link.code.value == "7KQ2M9XDPL4R")
    }

    @Test("A QR code of another URL gives nothing")
    func otherURL() async throws {
        #expect(try await reader.pairLink(in: png(of: "https://pawlaroid.example.com")) == nil)
    }

    @Test("A blank image gives nothing")
    func blankImage() async throws {
        let size = CGSize(width: 400, height: 400)
        let blank = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        #expect(try await reader.pairLink(in: #require(blank.pngData())) == nil)
    }

    @Test("Data that isn't an image gives nothing")
    func notAnImage() async throws {
        #expect(try await reader.pairLink(in: Data("not an image".utf8)) == nil)
    }

    @Test("A pairing link that can't be used throws its reason")
    func unusableLink() async throws {
        let data = try png(of: plainHTTPLink)
        await #expect(throws: PairLink.Refusal.server(.plainHTTPNotLocal(host: "pi.lan"))) {
            try await reader.pairLink(in: data)
        }
    }

    @Test("A usable link wins over an unusable one in the same photo")
    func usableLinkBesideUnusableOne() async throws {
        let link = try #require(try await reader.pairLink(in: png(of: plainHTTPLink, exampleLink)))
        #expect(link.server.origin == "http://192.168.1.20:7875")
    }
}
