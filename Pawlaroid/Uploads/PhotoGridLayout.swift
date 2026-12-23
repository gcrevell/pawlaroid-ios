import UIKit

@MainActor
enum PhotoGridLayout {
    static let statusCardKind = "status-card"

    private static let spacing: CGFloat = 6
    private static let margin: CGFloat = 16

    static func across(width: CGFloat, idiom: UIUserInterfaceIdiom) -> Int {
        let smallest: CGFloat = idiom == .pad ? 150 : 90
        return max(1, Int((width - 2 * margin + spacing) / (smallest + spacing)))
    }

    static func make() -> UICollectionViewCompositionalLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.boundarySupplementaryItems = [fullWidth(kind: statusCardKind, estimatedHeight: 140)]
        return UICollectionViewCompositionalLayout(sectionProvider: { _, environment in
            let width = environment.container.effectiveContentSize.width
            let count = across(width: width, idiom: environment.traitCollection.userInterfaceIdiom)
            let side = (width - 2 * margin - CGFloat(count - 1) * spacing) / CGFloat(count)
            let photo = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(side), heightDimension: .absolute(side)))
            let rowSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: rowSize, repeatingSubitem: photo, count: count)
            row.interItemSpacing = .fixed(spacing)

            let header = fullWidth(kind: UICollectionView.elementKindSectionHeader, estimatedHeight: 51)
            header.pinToVisibleBounds = true

            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin)
            section.supplementaryContentInsetsReference = .none
            section.boundarySupplementaryItems = [header]
            return section
        }, configuration: configuration)
    }

    private static func fullWidth(kind: String, estimatedHeight: CGFloat) -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
        return NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size, elementKind: kind, alignment: .top)
    }
}
