import Photos
import SatelliteNebula
import SwiftUI

final class PhotoCell: UICollectionViewCell {
    let thumbnail = UIImageView()
    let badge = PhotoBadge(frame: .zero)
    let length = UILabel()
    var hasSmallBadge = false { didSet { if hasSmallBadge != oldValue { setNeedsLayout() } } }
    var photo: PHAsset? {
        didSet {
            accessibilityLabel = photo.map { LibraryPhoto($0).spokenName }
            length.text = photo.flatMap { $0.mediaType == .video ? Self.length($0.duration) : nil }
            setNeedsLayout()
        }
    }
    var status: PhotoStatus? { didSet { if status != oldValue { showStatus() } } }
    /// Shows only while the photo uploads.
    var percent: Int? { didSet { if percent != oldValue { showStatus() } } }
    private var latestLoad = 0
    private var cancelLoad: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .image
        contentView.backgroundColor = UIColor(.surfaceRaised)
        contentView.clipsToBounds = true
        contentView.layer.cornerCurve = .continuous
        thumbnail.contentMode = .scaleAspectFill
        thumbnail.frame = contentView.bounds
        thumbnail.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(thumbnail)
        length.textColor = .white
        length.adjustsFontSizeToFitWidth = true
        length.minimumScaleFactor = 0.7
        length.layer.shadowOpacity = 0.75
        length.layer.shadowRadius = 2
        length.layer.shadowOffset = .zero
        contentView.addSubview(length)
        contentView.addSubview(badge)
    }

    required init?(coder: NSCoder) { fatalError("PhotoCell is only made in code. Register the class, not a nib.") }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layer.cornerRadius = bounds.width < 110 ? 12 : 14
        let margin: CGFloat = hasSmallBadge ? 5 : 7, size = badge.size(isSmall: hasSmallBadge)
        badge.frame = CGRect(origin: CGPoint(x: bounds.width - margin - size.width, y: bounds.height - margin - size.height), size: size)
        length.font = .monospacedDigitSystemFont(ofSize: hasSmallBadge ? 11 : 12, weight: .semibold)
        length.frame = CGRect(x: margin + 2, y: badge.frame.midY - 8, width: badge.frame.minX - margin - 6, height: 16)
        // A cut-off length reads as a wrong one.
        let smallest = length.font.withSize(length.font.pointSize * length.minimumScaleFactor)
        length.isHidden = (length.text ?? "").size(withAttributes: [.font: smallest]).width > length.frame.width
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        show { _ in {} }
        thumbnail.image = nil
        photo = nil
        status = nil
        percent = nil
    }

    private func showStatus() {
        badge.percent = status == .uploading ? percent : nil
        badge.status = status
        accessibilityValue = badge.percent.map { "uploading, \($0)%" } ?? status?.spokenName
        setNeedsLayout()
    }

    /// `load` starts loading a thumbnail, which can arrive more than once, and returns what cancels it.
    func show(_ load: (@escaping @MainActor (UIImage?) -> Void) -> () -> Void) {
        cancelLoad()
        latestLoad += 1
        cancelLoad = load { [weak self, latestLoad] image in
            guard let self, let image, latestLoad == self.latestLoad else { return }
            thumbnail.image = image
        }
    }

    static func length(_ seconds: TimeInterval) -> String? {
        Int(exactly: seconds.rounded()).map { Duration.seconds($0).formatted(.time(pattern: $0 < 3600 ? .minuteSecond : .hourMinuteSecond)) }
    }
}

final class PhotoHeader: UICollectionReusableView {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(.surfacePage)
        label.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = UIColor(.textPrimary)
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError("PhotoHeader is only made in code. Register the class, not a nib.") }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        // UIKit fades out a pinned header the next one pushes, which lets the photos behind it show.
        alpha = 1
    }
}

extension LibraryPhoto {
    var spokenName: String {
        let kind = switch mediaType {
        case .video: mediaSubtypes.contains(.videoScreenRecording) ? "Screen recording" : "Video"
        default: mediaSubtypes.contains(.photoScreenshot) ? "Screenshot" : mediaSubtypes.contains(.photoLive) ? "Live Photo" : "Photo"
        }
        return "\(kind), \(takenAt?.formatted(date: .long, time: .shortened) ?? "no date")"
    }
}
