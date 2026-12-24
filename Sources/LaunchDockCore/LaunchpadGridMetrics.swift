import Foundation
import CoreGraphics

/// Grid geometry shared by the expanded Launchpad panel (SwiftUI layout) and page reflow
/// (Core data). Keeping the arithmetic in Core makes the page capacity measurable by tests.
public struct LaunchpadGridMetrics: Equatable, Sendable {
    /// Default baseline values (also used when a caller supplies no custom grid appearance).
    public static let iconSize: CGFloat = 58
    public static let tileWidth: CGFloat = 96
    public static let tileHeight: CGFloat = 82
    public static let columnSpacing: CGFloat = 12
    public static let rowSpacing: CGFloat = 14
    public static let horizontalPadding: CGFloat = 24
    public static let verticalPadding: CGFloat = 20
    public static let headerHeight: CGFloat = 46
    public static let shelfHeight: CGFloat = 46
    /// The footer is the pinned-dock shelf only (the app grid scrolls vertically instead of paging).
    public static let footerHeight: CGFloat = shelfHeight
    public static let sectionSpacing: CGFloat = 12

    /// Minimum tile width keeps a full app label legible at the smallest grid icon size.
    public static let minTileWidth: CGFloat = 96
    /// Tile width beyond the icon width (label breathing room).
    public static let tileWidthInset: CGFloat = 38
    /// Tile height beyond the icon height (label gap + label line height).
    public static let tileHeightInset: CGFloat = 24
    /// Row gaps carry two extra points of air relative to column gaps.
    public static let rowSpacingExtra: CGFloat = 2

    /// Grid icon size in points.
    public var iconSize: CGFloat
    public var tileWidth: CGFloat
    public var tileHeight: CGFloat
    public var columnSpacing: CGFloat
    public var rowSpacing: CGFloat
    public var columns: Int
    public var rows: Int
    /// Height available to the grid between the header and the footer.
    public var gridHeight: CGFloat

    /// Maximum number of tiles a single page can show in this grid.
    public var capacity: Int { columns * rows }

    public init(
        iconSize: CGFloat = LaunchpadGridMetrics.iconSize,
        tileWidth: CGFloat = LaunchpadGridMetrics.tileWidth,
        tileHeight: CGFloat = LaunchpadGridMetrics.tileHeight,
        columnSpacing: CGFloat = LaunchpadGridMetrics.columnSpacing,
        rowSpacing: CGFloat = LaunchpadGridMetrics.rowSpacing,
        columns: Int,
        rows: Int,
        gridHeight: CGFloat
    ) {
        self.iconSize = iconSize
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.columnSpacing = columnSpacing
        self.rowSpacing = rowSpacing
        self.columns = columns
        self.rows = rows
        self.gridHeight = gridHeight
    }

    public static func metrics(
        for size: CGSize,
        iconSize requestedIconSize: CGFloat = LaunchpadGridMetrics.iconSize,
        spacing requestedSpacing: CGFloat = LaunchpadGridMetrics.columnSpacing
    ) -> LaunchpadGridMetrics {
        let width = max(0, size.width)
        let height = max(0, size.height)
        let rawIcon = requestedIconSize.isFinite ? requestedIconSize : LaunchpadGridMetrics.iconSize
        let icon = min(max(rawIcon, 20), 96)
        let spacing = requestedSpacing.isFinite ? max(0, requestedSpacing) : LaunchpadGridMetrics.columnSpacing
        let tileWidth = max(minTileWidth, icon + tileWidthInset)
        let tileHeight = icon + tileHeightInset
        let columnSpacing = spacing
        let rowSpacing = spacing + rowSpacingExtra
        let usableWidth = width - 2 * horizontalPadding
        let columns = max(1, Int(floor((usableWidth + columnSpacing) / (tileWidth + columnSpacing))))
        let gridHeight = max(0, height - 2 * verticalPadding - headerHeight - footerHeight - 2 * sectionSpacing)
        let rows = max(1, Int(floor((gridHeight + rowSpacing) / (tileHeight + rowSpacing))))
        return LaunchpadGridMetrics(
            iconSize: icon,
            tileWidth: tileWidth,
            tileHeight: tileHeight,
            columnSpacing: columnSpacing,
            rowSpacing: rowSpacing,
            columns: columns,
            rows: rows,
            gridHeight: gridHeight
        )
    }
}
