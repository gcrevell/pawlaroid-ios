import SatelliteNebula
import SwiftUI

final class PhotoBadge: UIImageView {
    var status: PhotoStatus? { didSet { if status != oldValue { showStatus() } } }
    var percent: Int? { didSet { if percent != oldValue { showPercent(slides: oldValue != nil) } } }
    private let rim = UIView()
    private let ring = UIView()
    private let ringTrack = CAShapeLayer(), ringFill = CAShapeLayer()
    private let number = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The badges use the light colors in dark mode too.
        overrideUserInterfaceStyle = .light
        contentMode = .center
        tintColor = .white
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 2.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        rim.layer.borderWidth = 1
        rim.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
        addSubview(rim)
        for (layer, opacity) in [(ringTrack, 0.34), (ringFill, 1)] {
            layer.fillColor = nil
            layer.strokeColor = UIColor.white.withAlphaComponent(opacity).cgColor
            layer.lineCap = .round
            ring.layer.addSublayer(layer)
        }
        ringFill.strokeEnd = 0
        addSubview(ring)
        number.textColor = .white
        addSubview(number)
        showStatus()
    }

    required init?(coder: NSCoder) { fatalError("PhotoBadge is only made in code. Call init(frame:).") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        rim.frame = bounds.insetBy(dx: -1, dy: -1)
        rim.layer.cornerRadius = rim.bounds.height / 2
        layOutRing()
        showStatus()
    }

    /// Sets the number's font too, since that decides the width.
    func size(isSmall: Bool) -> CGSize {
        let height: CGFloat = isSmall ? 22 : 26
        number.font = .monospacedDigitSystemFont(ofSize: isSmall ? 11 : 12, weight: .semibold)
        guard percent != nil else { return CGSize(width: height, height: height) }
        return CGSize(width: ceil(number.intrinsicContentSize.width) + (isSmall ? 29 : 36), height: height)
    }

    private func layOutRing() {
        let isSmall = bounds.height < 26, side: CGFloat = isSmall ? 13 : 16
        let x = percent == nil ? (bounds.width - side) / 2 : isSmall ? 5 : 6
        ring.frame = CGRect(x: x, y: (bounds.height - side) / 2, width: side, height: side)
        let left = ring.frame.maxX + (isSmall ? 4 : 5)
        number.frame = CGRect(x: left, y: 0, width: max(bounds.width - left, 0), height: bounds.height)
        let circle = UIBezierPath(
            arcCenter: CGPoint(x: side / 2, y: side / 2), radius: side * 6 / 16, startAngle: -.pi / 2, endAngle: .pi * 3 / 2, clockwise: true)
        for layer in [ringTrack, ringFill] {
            layer.path = circle.cgPath
            layer.lineWidth = side * 2.6 / 16
        }
    }

    private func showPercent(slides: Bool) {
        number.text = percent.map { "\($0)%" }
        CATransaction.begin()
        CATransaction.setDisableActions(!slides || UIAccessibility.isReduceMotionEnabled)
        ringFill.strokeEnd = CGFloat(percent ?? 0) / 100
        CATransaction.commit()
        setNeedsLayout()
    }

    private func showStatus() {
        isHidden = status == nil
        ring.isHidden = status != .uploading
        guard let status else { return }
        let configuration = UIImage.SymbolConfiguration(pointSize: bounds.height * 0.45, weight: .bold)
        image = status.symbol.flatMap { UIImage(systemName: $0, withConfiguration: configuration) }
        backgroundColor = UIColor(status.color)
    }
}

extension PhotoStatus {
    var spokenName: String {
        switch self {
        case .queued: "queued"
        case .uploading: "uploading"
        case .uploaded: "uploaded"
        case .failed: "couldn't upload"
        case .skipped: "skipped"
        }
    }

    /// Nil while uploading, which has a ring instead.
    fileprivate var symbol: String? {
        switch self {
        case .queued: "clock"
        case .uploading: nil
        case .uploaded: "checkmark"
        case .failed: "exclamationmark"
        case .skipped: "minus"
        }
    }

    fileprivate var color: Color {
        switch self {
        case .queued: Color(light: 0x262432, dark: 0x262432, lightOpacity: 0.94, darkOpacity: 0.94)
        case .uploading: .accentPrimaryDeep
        case .uploaded: .stateSuccess
        case .failed: .stateError
        case .skipped: .textMuted
        }
    }
}
