import SatelliteNebula
import SwiftUI

/// What slides out from the edge while the handle is held: a bar for each month, with the years beside them.
final class ScrubberDetails: UIView {
    struct Bars {
        let waiting = CAShapeLayer(), uploaded = CAShapeLayer()
    }

    var timeline: Timeline? { didSet { setNeedsLayout() } }
    let bars = Bars(), barsByHandle = Bars()
    let years = UIView()
    private let backdrop = CAGradientLayer(), guides = CAShapeLayer()
    private let slider = UIView(), line = UIView()
    private var track: ClosedRange<CGFloat> = 0...1
    private var handle: CGFloat = 0
    private var edge: CGFloat { bounds.width - safeAreaInsets.right }

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        // Larger years leave too little room beside them.
        maximumContentSizeCategory = .accessibilityLarge
        backdrop.startPoint = CGPoint(x: 0, y: 0.5)
        backdrop.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(backdrop)
        layer.addSublayer(guides)
        for bar in [bars.waiting, bars.uploaded, barsByHandle.waiting, barsByHandle.uploaded] {
            bar.lineCap = .round
            slider.layer.addSublayer(bar)
        }
        slider.transform = Self.slidOut
        line.backgroundColor = UIColor(.textPrimary)
        line.layer.cornerRadius = 1
        for view in [years, slider, line] { addSubview(view) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self, UITraitPreferredContentSizeCategory.self]) {
            (view: Self, _) in view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("ScrubberDetails is only made in code. Call init(frame:).") }

    private static let slidOut = CGAffineTransform(translationX: 110, y: 0)

    func show(_ isShown: Bool) {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) {
            self.alpha = isShown ? 1 : 0
            self.slider.transform = isShown ? .identity : Self.slidOut
        }
    }

    func follow(_ handle: CGFloat, on track: ClosedRange<CGFloat>) {
        if track != self.track {
            self.track = track
            setNeedsLayout()
        }
        self.handle = handle
        layOutByHandle()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isHighContrast = traitCollection.accessibilityContrast == .high
        let font = UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .medium), compatibleWith: traitCollection)
        let shownYears = timeline?.years(spacing: (font.lineHeight + 2) / (track.upperBound - track.lowerBound)) ?? []
        let lines = CGMutablePath()
        years.subviews.forEach { $0.removeFromSuperview() }
        for year in shownYears {
            let label = UILabel()
            label.text = year.name
            label.font = font
            label.textColor = UIColor(isHighContrast ? .textPrimary : .textSecondary)
            label.sizeToFit()
            label.center = CGPoint(x: edge - 108 - label.bounds.width / 2, y: y(year.place))
            years.addSubview(label)
            lines.addLines(between: [CGPoint(x: edge - 110, y: label.center.y), CGPoint(x: edge - 8, y: label.center.y)])
        }
        guides.path = lines
        guides.strokeColor = color(isHighContrast ? .borderMuted : .borderDefault)

        // The years are never on a clear photo.
        let solid = 108 + (years.subviews.map(\.bounds.width).max() ?? 0), width = solid / 0.65 + bounds.width - edge, top = track.lowerBound - 27
        backdrop.frame = CGRect(x: bounds.width - width, y: top, width: width, height: bounds.height - top)
        backdrop.colors = [color(.surfacePage.opacity(0)), color(.surfacePage.opacity(0.95))]
        backdrop.locations = [0, (solid / 0.65 - solid) / width as NSNumber]

        // The timeline can start and end mid-month, so the bars there can be closer together than the rest.
        let places = (timeline?.months ?? []).dropFirst().dropLast().map(\.place)
        let gap = zip(places, places.dropFirst()).map { y($1) - y($0) }.min() ?? 10
        for bars in [bars, barsByHandle] {
            bars.waiting.lineWidth = min(2.6, max(1, gap * 0.7))
            bars.uploaded.lineWidth = bars.waiting.lineWidth
            bars.waiting.strokeColor = color(isHighContrast ? .textMuted : .textMuted.mix(with: .surfacePage, by: 0.38, in: .device))
            bars.uploaded.strokeColor = color(isHighContrast && traitCollection.userInterfaceStyle == .dark ? .syntaxLavender : .accentPrimary)
        }
        draw(timeline?.months ?? [], in: bars) { _ in 0 }
        layOutByHandle()
    }

    private func color(_ color: Color) -> CGColor { UIColor(color).resolvedColor(with: traitCollection).cgColor }

    private func y(_ place: Double) -> CGFloat { track.lowerBound + place * (track.upperBound - track.lowerBound) }

    private func layOutByHandle() {
        line.frame = CGRect(x: edge - 110, y: handle - 1, width: 106, height: 2)
        let months = timeline?.months.filter { abs(y($0.place) - handle) < 40 } ?? []
        draw(months, in: barsByHandle) { gap in 10 * exp(-gap * gap / 242) }
    }

    private func draw(_ months: [Timeline.Month], in bars: Bars, extra: (_ gap: CGFloat) -> CGFloat) {
        let waiting = CGMutablePath(), uploaded = CGMutablePath()
        for month in months {
            let y = y(month.place), length = 2 + 82 * month.length + extra(y - handle)
            func add(_ length: CGFloat, to path: CGMutablePath) {
                path.addLines(between: [CGPoint(x: edge - 8, y: y), CGPoint(x: edge - 8 - length, y: y)])
            }
            if month.uploaded < 1 { add(length, to: waiting) }
            if month.uploaded > 0 { add(max(1, length * month.uploaded), to: uploaded) }
        }
        bars.waiting.path = waiting
        bars.uploaded.path = uploaded
    }
}
