import SatelliteNebula
import SwiftUI

final class PhotoBadge: UIImageView {
    var status: PhotoStatus? { didSet { if status != oldValue { showStatus() } } }
    private let rim = UIView()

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
        showStatus()
    }

    required init?(coder: NSCoder) { fatalError("PhotoBadge is only made in code. Call init(frame:).") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        rim.frame = bounds.insetBy(dx: -1, dy: -1)
        rim.layer.cornerRadius = rim.bounds.height / 2
        showStatus()
    }

    private func showStatus() {
        isHidden = status == nil
        guard let status else { return }
        let size = bounds.height * (status == .uploading ? 0.54 : 0.45)
        image = UIImage(systemName: status.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold))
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

    fileprivate var symbol: String {
        switch self {
        case .queued: "clock"
        case .uploading: "circle"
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
