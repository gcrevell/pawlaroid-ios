import SatelliteNebula
import SwiftUI
import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct ScrubberDetailsTests {
    private let screen = UIView()
    private let details = ScrubberDetails(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
    private let track: ClosedRange<CGFloat> = 200...800

    init() { screen.addSubview(details) }

    private func show(_ photos: [Timeline.Photo], handle: CGFloat = 200, section: PhotoSection? = nil, textSize: UIContentSizeCategory = .large) {
        screen.traitOverrides.preferredContentSizeCategory = textSize
        screen.updateTraitsIfNeeded()
        details.timeline = Timeline(photos, calendar: .current)
        details.follow(handle, on: track, in: section)
        details.layoutIfNeeded()
    }

    private func photos(_ year: Int, _ month: Int, _ count: Int, _ status: Timeline.Photo.Status = .waiting) -> [Timeline.Photo] {
        let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 10))
        return Array(repeating: Timeline.Photo(date: date, status: status), count: count)
    }

    @Test("A bar for each month ends 8 points from the edge, with its uploaded part on top")
    func bars() {
        show(photos(2026, 6, 100, .uploaded) + photos(2024, 6, 1, .uploaded) + photos(2024, 6, 3) + photos(2022, 6, 1), handle: 0)
        let lengths: [CGFloat] = [84, 2 + 82 * pow(0.04, 0.7), 2 + 82 * pow(0.01, 0.7)]
        #expect(details.bars.waiting.lines.map(\.maxX) == [394, 394])
        #expect(isClose(details.bars.waiting.lines.map(\.width), Array(lengths[1...])))
        #expect(isClose(details.bars.uploaded.lines.map(\.width), [84, lengths[1] / 4]))
        #expect(details.barsByHandle.waiting.lines.isEmpty && details.barsByHandle.uploaded.lines.isEmpty)
    }

    @Test("The bar at the handle is 10 points longer, uploaded part and all, and bars far from it stay as they are")
    func barsByHandle() throws {
        show(photos(2026, 6, 10, .uploaded) + photos(2024, 6, 5, .uploaded) + photos(2024, 6, 5) + photos(2022, 6, 10))
        let middle = details.bars.waiting.lines[0]
        details.follow(middle.minY, on: track, in: nil)
        #expect(isClose(details.barsByHandle.waiting.lines.map(\.width), [94]))
        #expect(isClose(details.barsByHandle.uploaded.lines.map(\.width), [47]))
        details.follow(middle.minY + 11, on: track, in: nil)
        #expect(isClose(details.barsByHandle.waiting.lines.map(\.width), [84 + 10 * exp(-0.5)]))
        #expect(isClose(details.bars.waiting.lines.map(\.width), [84, 84]))
    }

    @Test("Bars are thinner when there are too many months to keep them apart", arguments: [(10, 2.6), (25, 1.4)] as [(Int, CGFloat)])
    func thinBars(years: Int, width: CGFloat) {
        show((0..<years * 12).flatMap { photos(2026, 12 - $0, 1, .uploaded) })
        let bars = details.bars.uploaded, middle = bars.lines.dropFirst().dropLast()
        #expect(abs(bars.lineWidth - width) < 0.1)
        #expect(zip(middle, middle.dropFirst()).allSatisfy { $1.minY - $0.minY > bars.lineWidth })
        #expect(details.barsByHandle.waiting.lineWidth == bars.lineWidth)
    }

    @Test("With Increase Contrast, the uploaded part is lighter in dark mode, where the waiting part gets lighter", arguments: [
        (.light, .high, .accentPrimary), (.dark, .normal, .accentPrimary), (.dark, .high, .syntaxLavender),
    ] as [(UIUserInterfaceStyle, UIAccessibilityContrast, Color)])
    func increaseContrast(style: UIUserInterfaceStyle, contrast: UIAccessibilityContrast, color: Color) {
        details.traitOverrides.userInterfaceStyle = style
        details.traitOverrides.accessibilityContrast = contrast
        details.updateTraitsIfNeeded()
        show(photos(2026, 6, 1))
        #expect(details.bars.uploaded.strokeColor == UIColor(color).resolvedColor(with: details.traitCollection).cgColor)
    }

    @Test("Moving the handle to another section doesn't lay out the bars and years again")
    func barsOnce() {
        show(photos(2026, 6, 10) + photos(2024, 6, 5), section: PhotoSection(name: "June", photos: 0..<10))
        let year = details.years.subviews.first
        details.follow(500, on: track, in: PhotoSection(name: "Earlier this month", photos: 0..<1000))
        details.layoutIfNeeded()
        #expect(year != nil && details.years.subviews.first === year)
    }

    @Test("The years are beside the bars, and leave some out before they overlap", arguments: [
        (15, .large, 1), (60, .large, 2), (15, .accessibilityExtraExtraExtraLarge, 1), (30, .accessibilityExtraExtraExtraLarge, 2),
    ] as [(Int, UIContentSizeCategory, Int)])
    func years(count: Int, textSize: UIContentSizeCategory, step: Int) {
        show((0..<count).flatMap { photos(2026 - $0, 1, 1) }, textSize: textSize)
        let labels = details.years.subviews.compactMap { $0 as? UILabel }
        #expect(labels.map(\.text) == stride(from: 2026, to: 2026 - count, by: -step).map(String.init))
        #expect(labels.allSatisfy { $0.frame.maxX == 294 })
        #expect(zip(labels, labels.dropFirst()).allSatisfy { $0.frame.maxY <= $1.frame.minY })
    }

    @Test("The bubble stays on screen and clear of the bars, with its whole text", arguments: [
        .large, .accessibilityExtraExtraExtraLarge,
    ] as [UIContentSizeCategory], [200, 800])
    func bubble(textSize: UIContentSizeCategory, handle: CGFloat) {
        for name in ["Today", "September 30", "Earlier this month"] {
            show(photos(2026, 6, 1) + photos(2012, 6, 1), handle: handle, section: PhotoSection(name: name, photos: 0..<12_345), textSize: textSize)
            let frame = details.bubble.frame
            #expect(frame.minX > 15.99 && frame.maxX < 402 - 117.99)
            #expect(frame.minY >= 168 && frame.maxY <= 874)
            #expect(details.name.bounds.width >= details.name.intrinsicContentSize.width || details.name.bounds.height > details.name.font.lineHeight * 1.5)
            #expect(details.count.frame.maxY < details.bubble.bounds.height)
            #expect(textSize != .large || frame.height == 59)
        }
    }

    @Test("VoiceOver doesn't see any of it")
    func voiceOver() {
        #expect(details.accessibilityElementsHidden)
    }

    private func isClose(_ lengths: [CGFloat], _ expected: [CGFloat]) -> Bool {
        lengths.count == expected.count && zip(lengths, expected).allSatisfy { abs($0 - $1) < 0.001 }
    }
}

private extension CAShapeLayer {
    var lines: [CGRect] {
        var lines: [CGRect] = [], start = CGPoint.zero
        path?.applyWithBlock { element in
            let point = element.pointee.points[0]
            if element.pointee.type == .addLineToPoint {
                lines.append(CGRect(x: min(start.x, point.x), y: point.y, width: abs(start.x - point.x), height: 0))
            }
            start = point
        }
        return lines
    }
}
