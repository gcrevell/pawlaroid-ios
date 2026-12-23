import SatelliteNebula
import SwiftUI

final class PhotoCell: UICollectionViewCell {
    let thumbnail = UIImageView()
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
    }

    required init?(coder: NSCoder) { fatalError("PhotoCell is only made in code. Register the class, not a nib.") }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layer.cornerRadius = bounds.width < 110 ? 12 : 14
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        show { _ in {} }
        thumbnail.image = nil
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
