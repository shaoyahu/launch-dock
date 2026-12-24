import Foundation
import CoreGraphics

/// What is being dragged inside the launchpad library grid.
public enum LibraryDragKind: Equatable, Sendable {
    case app(appID: String, sourceFolder: UUID?)
    case folder(folderID: UUID)
}

/// Resolved drop action for the launchpad grid.
public enum LibraryDropResolution: Equatable, Sendable {
    /// No move (e.g. dropping an item onto itself or into its own folder).
    case none
    /// Insert at a flattened reading-order boundary: before `flatIndex`, or at the end when
    /// `flatIndex` is at least the node count.
    case insert(flatIndex: Int)
    /// Create a folder from the dragged app and the target app.
    case combineWithApp(appID: String)
    /// Add the dragged app to an existing folder.
    case addToFolder(folderID: UUID)
}

/// Geometry of the vertically scrolling launchpad grid. Kept in Core so drop positions can be
/// verified by unit tests without a running window.
public struct LibraryGridGeometry: Equatable, Sendable {
    public let columns: Int
    public let tileWidth: CGFloat
    public let tileHeight: CGFloat
    public let columnSpacing: CGFloat
    public let rowSpacing: CGFloat
    public let containerWidth: CGFloat
    /// Top inset of the grid content inside the drop container (the vertical padding).
    public let verticalInset: CGFloat

    public init(
        metrics: LaunchpadGridMetrics,
        containerWidth: CGFloat,
        verticalInset: CGFloat = 0
    ) {
        self.columns = max(1, metrics.columns)
        self.tileWidth = metrics.tileWidth
        self.tileHeight = metrics.tileHeight
        self.columnSpacing = metrics.columnSpacing
        self.rowSpacing = metrics.rowSpacing
        self.containerWidth = max(0, containerWidth)
        self.verticalInset = verticalInset
    }

    private var columnPitch: CGFloat { tileWidth + columnSpacing }
    private var rowPitch: CGFloat { tileHeight + rowSpacing }

    public var contentWidth: CGFloat {
        CGFloat(columns) * tileWidth + CGFloat(max(0, columns - 1)) * columnSpacing
    }

    public var leadingX: CGFloat {
        max(0, (containerWidth - contentWidth) / 2)
    }

    public func tileRect(at index: Int, itemCount: Int? = nil) -> CGRect {
        let safeIndex = max(0, index)
        let row = safeIndex / columns
        let column = safeIndex % columns
        let x = leadingX + CGFloat(column) * columnPitch
        let y = verticalInset + CGFloat(row) * rowPitch
        return CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
    }

    private func rowCount(for itemCount: Int) -> Int {
        max(1, (itemCount + columns - 1) / columns)
    }

    /// Tile whose full cell contains the point, or nil when the point is in a gap/margin.
    public func tileIndex(at point: CGPoint, itemCount: Int) -> Int? {
        guard itemCount > 0 else { return nil }
        let rows = rowCount(for: itemCount)
        let rawRow = (point.y - verticalInset - tileHeight / 2) / rowPitch
        let row = min(max(Int(rawRow.rounded()), 0), rows - 1)
        let rawColumn = (point.x - leadingX - tileWidth / 2) / columnPitch
        let column = min(max(Int(rawColumn.rounded()), 0), columns - 1)
        let index = row * columns + column
        guard index >= 0, index < itemCount else { return nil }
        let rect = tileRect(at: index, itemCount: itemCount)
        return rect.contains(point) ? index : nil
    }

    /// Insertion boundary in flattened reading order for an arbitrary point. Positions within a
    /// tile snap left/right of its center; gaps use the nearest column; empty space below the
    /// last row inserts at the end.
    public func insertionIndex(at point: CGPoint, itemCount: Int) -> Int {
        guard itemCount > 0 else { return 0 }
        let rows = rowCount(for: itemCount)
        let lastRowBottom = verticalInset + CGFloat(rows - 1) * rowPitch + tileHeight
        if point.y > lastRowBottom { return itemCount }

        let rawRow = (point.y - verticalInset - tileHeight / 2) / rowPitch
        let row = min(max(Int(rawRow.rounded()), 0), rows - 1)
        let rawColumn = (point.x - leadingX - tileWidth / 2) / columnPitch
        let column = min(max(Int(rawColumn.rounded()), 0), columns - 1)
        let cell = row * columns + column
        if cell >= itemCount { return itemCount }
        let centerX = leadingX + CGFloat(column) * columnPitch + tileWidth / 2
        return min(itemCount, cell + (point.x > centerX ? 1 : 0))
    }

    /// Fraction of a tile width at each side used for reordering. Dropping in the center of an
    /// app tile creates a folder; dropping in the center of a folder tile adds to that folder.
    public static let edgeZoneRatio: CGFloat = 0.25

    public func resolve(
        location: CGPoint,
        nodes: [FlatLibraryNode],
        dragged: LibraryDragKind
    ) -> LibraryDropResolution {
        let count = nodes.count
        guard count > 0,
              let index = tileIndex(at: location, itemCount: count) else {
            return .insert(flatIndex: insertionIndex(at: location, itemCount: count))
        }
        let node = nodes[index].node
        let rect = tileRect(at: index, itemCount: count)
        let ratio = rect.width > 0 ? (location.x - rect.minX) / rect.width : 0.5
        let inEdgeZone = ratio < Self.edgeZoneRatio || ratio > (1 - Self.edgeZoneRatio)

        switch dragged {
        case .folder(let folderID):
            if case .folder(let targetID) = node, targetID == folderID { return .none }
            return .insert(flatIndex: insertionIndex(at: location, itemCount: count))

        case .app(let appID, let sourceFolder):
            switch node {
            case .app(let targetID):
                if targetID == appID { return .none }
                if inEdgeZone {
                    return .insert(flatIndex: insertionIndex(at: location, itemCount: count))
                }
                return .combineWithApp(appID: targetID)
            case .folder(let folderID):
                if sourceFolder == folderID { return .none }
                if inEdgeZone {
                    return .insert(flatIndex: insertionIndex(at: location, itemCount: count))
                }
                return .addToFolder(folderID: folderID)
            }
        }
    }
}
