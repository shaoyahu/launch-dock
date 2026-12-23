import Foundation
import CoreGraphics

/// Grid geometry shared by the expanded Launchpad panel (SwiftUI layout) and page reflow
/// (Core data). Keeping the arithmetic in Core makes the page capacity measurable by tests.
public struct LaunchpadGridMetrics: Equatable, Sendable {
    public static let iconSize: CGFloat = 58
    public static let tileWidth: CGFloat = 96
    public static let tileHeight: CGFloat = 82
    public static let columnSpacing: CGFloat = 12
    public static let rowSpacing: CGFloat = 14
    public static let horizontalPadding: CGFloat = 24
    public static let verticalPadding: CGFloat = 20
    public static let headerHeight: CGFloat = 46
    public static let dotsHeight: CGFloat = 16
    public static let footerSpacing: CGFloat = 8
    public static let shelfHeight: CGFloat = 46
    /// Page dots row + spacing + pinned-dock shelf row.
    public static let footerHeight: CGFloat = dotsHeight + footerSpacing + shelfHeight
    public static let sectionSpacing: CGFloat = 12

    public var columns: Int
    public var rows: Int
    /// Maximum number of tiles a single page can show in this grid.
    public var capacity: Int { columns * rows }
    /// Height available to the grid between the header and the footer.
    public var gridHeight: CGFloat

    public static func metrics(for size: CGSize) -> LaunchpadGridMetrics {
        let width = max(0, size.width)
        let height = max(0, size.height)
        let usableWidth = width - 2 * horizontalPadding
        let columns = max(1, Int(floor((usableWidth + columnSpacing) / (tileWidth + columnSpacing))))
        let gridHeight = max(0, height - 2 * verticalPadding - headerHeight - footerHeight - 2 * sectionSpacing)
        let rows = max(1, Int(floor((gridHeight + rowSpacing) / (tileHeight + rowSpacing))))
        return LaunchpadGridMetrics(columns: columns, rows: rows, gridHeight: gridHeight)
    }
}
