import Foundation
import Vision

struct QRCodeReader: Sendable {
    func pairLink(in imageData: Data) async throws(PairLink.Refusal) -> PairLink? {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        guard let observations = try? await request.perform(on: imageData) else { return nil }
        return try Self.pairLink(in: observations.compactMap(\.payloadString))
    }

    /// The first payload that is a usable link. If none is, the first refusal, or nil when no payload is a pairing link.
    static func pairLink(in payloads: [String]) throws(PairLink.Refusal) -> PairLink? {
        var firstRefusal: PairLink.Refusal?
        for payload in payloads {
            do {
                if let link = try PairLink(payload) { return link }
            } catch {
                firstRefusal = firstRefusal ?? error
            }
        }
        if let firstRefusal { throw firstRefusal }
        return nil
    }
}
