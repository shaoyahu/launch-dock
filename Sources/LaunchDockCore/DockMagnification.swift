import Foundation
import CoreGraphics

/// One cell of a collapsed strip used by the pointer-magnification layout.
public struct DockMagnifyCell: Equatable, Sendable {
    public var along: CGFloat
    public var cross: CGFloat
    /// Separators and mirror dividers keep their base size while tiles magnify.
    public var scales: Bool

    public init(along: CGFloat, cross: CGFloat, scales: Bool = true) {
        self.along = along
        self.cross = cross
        self.scales = scales
    }
}

/// Pointer magnification result for every strip cell, in strip (content) order.
///
/// Cell centers are `baseCenter + offset` and their visual sizes are `baseSize * scale`.
/// Rendering anchors each tile on the screen-edge side, so a tile grows away from its edge
/// and its center is moved along the strip axis by `offsets`.
public struct DockMagnifyLayout: Equatable, Sendable {
    public let scales: [CGFloat]
    public let offsets: [CGFloat]
    /// Span occupied by all scaled cells plus the adjusted gaps between them.
    public let totalSpan: CGFloat
    /// Gap between adjacent scaled cells after fitting the magnified row into the strip.
    public let spacing: CGFloat
    /// Scale the pointer's exact location would receive at the configured strength.
    public let peakScale: CGFloat
    /// Attenuation applied to the whole scale curve when even the hovered tile cannot fit at
    /// full strength (1 = full curve amplitude; tight docks normally narrow the influence
    /// radius instead so the hovered tile stays at full strength).
    public let amplitude: CGFloat

    public init(
        scales: [CGFloat],
        offsets: [CGFloat],
        totalSpan: CGFloat,
        spacing: CGFloat,
        peakScale: CGFloat,
        amplitude: CGFloat
    ) {
        self.scales = scales
        self.offsets = offsets
        self.totalSpan = totalSpan
        self.spacing = spacing
        self.peakScale = peakScale
        self.amplitude = amplitude
    }

    public static func identity(
        count: Int,
        totalSpan: CGFloat = 0,
        spacing: CGFloat = 0,
        peakScale: CGFloat = 1
    ) -> DockMagnifyLayout {
        DockMagnifyLayout(
            scales: Array(repeating: 1, count: count),
            offsets: Array(repeating: 0, count: count),
            totalSpan: totalSpan,
            spacing: spacing,
            peakScale: peakScale,
            amplitude: 0
        )
    }

    public func scale(at index: Int) -> CGFloat {
        guard scales.indices.contains(index) else { return 1 }
        return scales[index]
    }

    public func offset(at index: Int) -> CGFloat {
        guard offsets.indices.contains(index) else { return 0 }
        return offsets[index]
    }
}

/// Pure geometry for the macOS-Dock-style pointer magnification on a collapsed strip.
///
/// The effect is a fisheye centered at the pointer along the strip axis: the pointer's base
/// position stays visually fixed (until a boundary pushes the row back), the hovered item grows
/// to `peakScale`, neighbours taper off with a cosine bell, and the row fits inside the strip
/// by shrinking the gaps and—only when needed—attenuating the whole scale curve.
public enum DockMagnification {
    /// Extra scale of the hovered item at full strength (1.65× at 100%, like the system Dock's
    /// default 48 pt → 80 pt magnification).
    public static let maxGrowth: CGFloat = 0.65
    /// Breathing space kept between the magnified row and the pill ends along the strip axis.
    public static let minEndInset: CGFloat = 4
    /// Safety margin added to the overlay stage so antialiased edges are never clipped.
    public static let stageSlack: CGFloat = 2

    public static func clampStrength(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    /// Scale of the item directly under the pointer at `strength` (0...1).
    public static func maxScale(for strength: Double) -> CGFloat {
        1 + maxGrowth * CGFloat(clampStrength(strength))
    }

    /// Influence radius along the strip axis. It grows with the icon size so the number of
    /// enlarged neighbours stays visually stable across icon sizes and spacings.
    public static func influenceRadius(iconSize: CGFloat, spacing: CGFloat) -> CGFloat {
        let icon = max(0, iconSize)
        let gap = spacing.isFinite ? max(0, spacing) : 0
        return max(1, icon * 3 + gap)
    }

    /// Cosine bell: 1 at the pointer, 0 beyond `radius`, smooth derivative at both ends.
    public static func falloff(distance: CGFloat, radius: CGFloat) -> CGFloat {
        guard radius > 0, distance.isFinite else { return 0 }
        let d = abs(distance)
        guard d < radius else { return 0 }
        return CGFloat(0.5 * (1 + cos(Double.pi * Double(d / radius))))
    }

    public static func cells(
        for dock: DockConfig,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> [DockMagnifyCell] {
        DockStripCalculator.segments(
            for: dock,
            mirroredWindowCount: mirroredWindowCount,
            transientAppCount: transientAppCount
        ).map {
            DockMagnifyCell(along: $0.along, cross: $0.cross, scales: $0.magnifies)
        }
    }

    public static func layout(
        for dock: DockConfig,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0,
        pointer: CGFloat?
    ) -> DockMagnifyLayout {
        layout(
            cells: cells(
                for: dock,
                mirroredWindowCount: mirroredWindowCount,
                transientAppCount: transientAppCount
            ),
            spacing: CGFloat(dock.appearance.spacing),
            iconSize: CGFloat(dock.appearance.iconSize),
            strength: dock.appearance.magnification,
            pointer: pointer
        )
    }

    /// Computes per-cell scale and along-axis offset for a pointer at `pointer` in the strip
    /// content coordinate space (0 = trailing content padding start for vertical edges / left
    /// content padding for horizontal edges).
    public static func layout(
        cells: [DockMagnifyCell],
        spacing: CGFloat,
        iconSize: CGFloat,
        strength: Double,
        pointer: CGFloat?
    ) -> DockMagnifyLayout {
        let count = cells.count
        let gap = spacing.isFinite ? max(0, spacing) : 0
        let peak = maxScale(for: strength)
        let padding = DockStripCalculator.padding
        let baseWidths = cells.reduce(CGFloat(0)) { $0 + $1.along }
        let baseSpan = baseWidths + gap * CGFloat(max(0, count - 1))
        guard count > 0 else {
            return DockMagnifyLayout(
                scales: [],
                offsets: [],
                totalSpan: 0,
                spacing: gap,
                peakScale: peak,
                amplitude: 0
            )
        }
        let identity = DockMagnifyLayout.identity(
            count: count,
            totalSpan: baseSpan,
            spacing: gap,
            peakScale: peak
        )
        guard let pointer, pointer.isFinite, peak > 1,
              cells.contains(where: { $0.scales && $0.along > 0 }) else {
            return identity
        }

        var starts: [CGFloat] = []
        var centers: [CGFloat] = []
        starts.reserveCapacity(count)
        centers.reserveCapacity(count)
        var cursor = padding
        for cell in cells {
            starts.append(cursor)
            centers.append(cursor + cell.along / 2)
            cursor += cell.along + gap
        }
        let baseRowEnd = padding + baseSpan

        let maxRadius = influenceRadius(iconSize: iconSize, spacing: gap)
        let peakDelta = peak - 1
        let distances = (0..<count).map { abs(pointer - centers[$0]) }

        func deltas(forRadius radius: CGFloat) -> ([CGFloat], CGFloat) {
            var deltas = [CGFloat](repeating: 0, count: count)
            var growth: CGFloat = 0
            for index in 0..<count where cells[index].scales && cells[index].along > 0 {
                let factor = falloff(distance: distances[index], radius: radius)
                let delta = peakDelta * factor
                deltas[index] = delta
                growth += cells[index].along * delta
            }
            return (deltas, growth)
        }

        // Growth can consume the base gaps and the spare padding on both ends of the strip.
        let availableStart = min(minEndInset, padding)
        let availableSpan = baseSpan + 2 * max(0, padding - availableStart)
        let budget = gap * CGFloat(max(0, count - 1)) + 2 * max(0, padding - availableStart)
        guard budget > 0.000_001 else { return identity }

        let (fullDeltas, fullGrowth) = deltas(forRadius: maxRadius)
        guard fullGrowth > 0.000_001 else { return identity }

        var requestedDelta = fullDeltas
        var growthUsed = fullGrowth
        var amplitude: CGFloat = 1

        if fullGrowth > budget + 0.000_001 {
            // The hovered tile keeps priority: first narrow the influence radius so fewer
            // neighbours grow, and only shrink the whole curve when even the tile directly
            // under the pointer cannot fit at full strength.
            let exactCenterGrowth = (0..<count).reduce(CGFloat(0)) { total, index in
                guard cells[index].scales, cells[index].along > 0, distances[index] < 0.000_001 else { return total }
                return total + cells[index].along * peakDelta
            }
            if exactCenterGrowth > 0 && budget <= exactCenterGrowth + 0.000_001 {
                let k = max(0, min(1, budget / exactCenterGrowth))
                amplitude = k
                requestedDelta = (0..<count).map { index in
                    cells[index].scales && cells[index].along > 0 && distances[index] < 0.000_001
                        ? peakDelta * k
                        : 0
                }
                growthUsed = exactCenterGrowth * k
            } else {
                var low: CGFloat = 0
                var high: CGFloat = maxRadius
                for _ in 0..<40 {
                    let mid = (low + high) / 2
                    if deltas(forRadius: mid).1 <= budget {
                        low = mid
                    } else {
                        high = mid
                    }
                }
                let fitted = deltas(forRadius: low)
                requestedDelta = fitted.0
                growthUsed = fitted.1
            }
        }
        guard growthUsed > 0.000_001 else { return identity }

        var scales = [CGFloat](repeating: 1, count: count)
        for index in 0..<count {
            scales[index] = 1 + requestedDelta[index]
        }
        let widths = zip(cells, scales).map { $0.along * $1 }
        let totalWidths = widths.reduce(0, +)
        let remaining = max(0, budget - growthUsed)
        let newGap: CGFloat = count > 1 ? min(gap, remaining / CGFloat(count - 1)) : 0
        let totalSpan = totalWidths + newGap * CGFloat(max(0, count - 1))

        var visualStarts = [CGFloat](repeating: 0, count: count)
        var visualEnds = [CGFloat](repeating: 0, count: count)
        var flow: CGFloat = 0
        for index in 0..<count {
            visualStarts[index] = flow
            flow += widths[index]
            visualEnds[index] = flow
            if index < count - 1 { flow += newGap }
        }

        // Map the base point under the pointer to its pre-translation magnified position.
        let mappedPointer: CGFloat
        if pointer <= padding {
            mappedPointer = pointer - padding
        } else if pointer >= baseRowEnd {
            mappedPointer = totalSpan + (pointer - baseRowEnd)
        } else {
            var mapped: CGFloat?
            for index in 0..<count {
                let baseStart = starts[index]
                let baseEnd = baseStart + cells[index].along
                if pointer <= baseEnd {
                    let fraction = cells[index].along > 0
                        ? (pointer - baseStart) / cells[index].along
                        : 0
                    mapped = visualStarts[index] + fraction * (visualEnds[index] - visualStarts[index])
                    break
                }
                if index < count - 1 {
                    let gapEnd = baseEnd + gap
                    if pointer <= gapEnd {
                        let fraction = gap > 0 ? (pointer - baseEnd) / gap : 0
                        mapped = visualEnds[index] + fraction * newGap
                        break
                    }
                }
            }
            mappedPointer = mapped ?? totalSpan
        }

        // Anchor the mapped pointer under the cursor, clamped inside the available track.
        let availablePointer = pointer - availableStart
        let maxRowStart = max(0, availableSpan - totalSpan)
        let rowStart = min(max(availablePointer - mappedPointer, 0), maxRowStart)
        let rowOrigin = availableStart + rowStart

        var offsets = [CGFloat](repeating: 0, count: count)
        for index in 0..<count {
            let visualCenter = rowOrigin + visualStarts[index] + widths[index] / 2
            offsets[index] = visualCenter - centers[index]
        }
        return DockMagnifyLayout(
            scales: scales,
            offsets: offsets,
            totalSpan: totalSpan,
            spacing: newGap,
            peakScale: peak,
            amplitude: amplitude
        )
    }

    /// Extra thickness the overlay stage needs away from the screen edge so a fully magnified
    /// tile is never clipped by its window.
    public static func stageHeadroom(
        stripThickness: CGFloat,
        cells: [DockMagnifyCell],
        strength: Double
    ) -> CGFloat {
        let peak = maxScale(for: strength)
        guard peak > 1, stripThickness > 0 else { return 0 }
        var overshoot: CGFloat = 0
        for cell in cells where cell.scales && cell.cross > 0 {
            // Every cell is centered in the strip cross-axis; scaling is anchored on the edge
            // side, so the far edge lands at (T - C) / 2 + C * peak.
            let farEdge = (stripThickness - cell.cross) / 2 + cell.cross * peak
            overshoot = max(overshoot, farEdge - stripThickness)
        }
        guard overshoot > 0 else { return 0 }
        return ceil(overshoot) + stageSlack
    }

    public static func stageHeadroom(
        for dock: DockConfig,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> CGFloat {
        guard dock.appearance.magnification > 0 else { return 0 }
        let metrics = DockStripCalculator.metrics(
            for: dock,
            mirroredWindowCount: mirroredWindowCount,
            transientAppCount: transientAppCount
        )
        return stageHeadroom(
            stripThickness: metrics.thickness,
            cells: cells(
                for: dock,
                mirroredWindowCount: mirroredWindowCount,
                transientAppCount: transientAppCount
            ),
            strength: dock.appearance.magnification
        )
    }

    /// Screen-frame (AppKit coordinates) of the magnification overlay: the strip frame grown
    /// only on the side facing away from the screen edge.
    public static func stageFrame(stripFrame: CGRect, edge: Edge, headroom: CGFloat) -> CGRect {
        let extra = headroom.isFinite ? max(0, headroom) : 0
        guard extra > 0 else { return stripFrame }
        switch edge {
        case .bottom:
            return CGRect(x: stripFrame.minX, y: stripFrame.minY, width: stripFrame.width, height: stripFrame.height + extra)
        case .top:
            return CGRect(x: stripFrame.minX, y: stripFrame.minY - extra, width: stripFrame.width, height: stripFrame.height + extra)
        case .left:
            return CGRect(x: stripFrame.minX, y: stripFrame.minY, width: stripFrame.width + extra, height: stripFrame.height)
        case .right:
            return CGRect(x: stripFrame.minX - extra, y: stripFrame.minY, width: stripFrame.width + extra, height: stripFrame.height)
        }
    }
}

/// Base frame of one cell inside the magnification overlay stage, in unflipped AppKit
/// coordinates (origin bottom-left, y up), plus the layer anchor position (cell center).
public struct DockMagnifyCellFrame: Equatable, Sendable {
    public let frame: CGRect
    public let center: CGPoint

    public init(frame: CGRect, center: CGPoint) {
        self.frame = frame
        self.center = center
    }
}

/// Target placement for one overlay layer anchored at its bottom-left origin (`anchorPoint`
/// `(0, 0)`, matching AppKit layer-backed views).
public struct DockMagnifyLayerPlacement: Equatable, Sendable {
    public let scale: CGFloat
    public let origin: CGPoint

    public init(scale: CGFloat, origin: CGPoint) {
        self.scale = scale
        self.origin = origin
    }
}

/// Pure geometry shared by the AppKit magnification overlay and its tests. The interactive strip
/// and the overlay both center the same padded row computed from `DockStripCalculator` cells;
/// these helpers keep overlay placement and edge-anchored growth verifiable without AppKit.
public enum DockMagnifyOverlayGeometry {
    /// Computes the identity (unmagnified) frame for every overlay cell. `pillSize` is the base
    /// strip frame size, `stageSize` the overlay stage size (grown away from the screen edge by
    /// `headroom`), and `contentOrigin` the padded row origin reported by the interactive strip
    /// (scroll offset). Coordinates are AppKit bottom-left y-up.
    public static func baseFrames(
        edge: Edge,
        pillSize: CGSize,
        headroom: CGFloat,
        spacing: CGFloat,
        cells: [DockMagnifyCell],
        contentOrigin: CGPoint,
        stageSize: CGSize
    ) -> [DockMagnifyCellFrame] {
        guard pillSize.width > 0, pillSize.height > 0, stageSize.width > 0, stageSize.height > 0, !cells.isEmpty else {
            return []
        }
        let vertical = edge.isVertical
        let pillAlong = vertical ? pillSize.height : pillSize.width
        let pillCross = vertical ? pillSize.width : pillSize.height
        let gap = spacing.isFinite ? max(0, spacing) : 0
        let headroom = headroom.isFinite ? max(0, headroom) : 0
        let rowAlong = cells.reduce(CGFloat(0)) { $0 + $1.along } + gap * CGFloat(max(0, cells.count - 1))
        let startAlong = (pillAlong - rowAlong) / 2
        let crossCenter = pillCross / 2
        let pillOrigin: CGPoint
        switch edge {
        case .bottom: pillOrigin = CGPoint(x: 0, y: headroom)
        case .top, .left: pillOrigin = .zero
        case .right: pillOrigin = CGPoint(x: headroom, y: 0)
        }
        var result: [DockMagnifyCellFrame] = []
        result.reserveCapacity(cells.count)
        var cursor = startAlong
        for cell in cells {
            let alongCenter = cursor + cell.along / 2
            let cellWidth = vertical ? cell.cross : cell.along
            let cellHeight = vertical ? cell.along : cell.cross
            let topX: CGFloat
            let topY: CGFloat
            if vertical {
                topX = pillOrigin.x + contentOrigin.x + crossCenter - cellWidth / 2
                topY = pillOrigin.y + contentOrigin.y + alongCenter - cellHeight / 2
            } else {
                topX = pillOrigin.x + contentOrigin.x + alongCenter - cellWidth / 2
                topY = pillOrigin.y + contentOrigin.y + crossCenter - cellHeight / 2
            }
            // Stage coordinates are top-left; AppKit layers are bottom-left y-up.
            let appKitY = stageSize.height - topY - cellHeight
            let frame = CGRect(x: topX, y: appKitY, width: cellWidth, height: cellHeight)
            result.append(DockMagnifyCellFrame(
                frame: frame,
                center: CGPoint(x: frame.midX, y: frame.midY)
            ))
            cursor += cell.along + gap
        }
        return result
    }

    /// Computes the layer scale and bottom-left origin for a cell whose layer is anchored at
    /// `(0, 0)`. Scaling mirrors SwiftUI's edge anchors: the screen-edge side stays fixed and
    /// the cell grows away from it; bottom/top cells stay horizontally centered, left/right
    /// cells stay vertically centered. The layout offset runs along the strip axis in top-left
    /// (axis-forward) coordinates, so vertical-axis offsets are negated for AppKit y-up.
    public static func layerPlacement(
        edge: Edge,
        cellSize: CGSize,
        baseCenter: CGPoint,
        scale rawScale: CGFloat,
        offset rawOffset: CGFloat,
        scales: Bool
    ) -> DockMagnifyLayerPlacement {
        let safeScale = rawScale.isFinite && rawScale > 0 ? rawScale : 1
        let safeOffset = rawOffset.isFinite ? rawOffset : 0
        let scale = scales ? safeScale : 1
        let offset = scales ? safeOffset : 0
        let width = cellSize.width
        let height = cellSize.height
        let baseX = baseCenter.x - width / 2
        let baseY = baseCenter.y - height / 2
        let scaledWidth = width * scale
        let scaledHeight = height * scale
        let origin: CGPoint
        switch edge {
        case .bottom:
            origin = CGPoint(
                x: baseX + (width - scaledWidth) / 2 + offset,
                y: baseY
            )
        case .top:
            origin = CGPoint(
                x: baseX + (width - scaledWidth) / 2 + offset,
                y: baseY + height - scaledHeight
            )
        case .left:
            origin = CGPoint(
                x: baseX,
                y: baseY + (height - scaledHeight) / 2 - offset
            )
        case .right:
            origin = CGPoint(
                x: baseX + width - scaledWidth,
                y: baseY + (height - scaledHeight) / 2 - offset
            )
        }
        return DockMagnifyLayerPlacement(scale: scale, origin: origin)
    }
}

/// SwiftUI identities for overlaid strip tiles. Each overlay tile is hosted in its own
/// `NSHostingView` whose root observes `AppModel`, but the leaf tile views receive only stable
/// references and non-capturing closures. SwiftUI therefore treats their inputs as unchanged
/// and skips their bodies when a badge, running indicator, name or title changes; keying the
/// leaf with these fingerprints forces a fresh render exactly when a displayed value changes.
/// Pure so the covered fields are unit-testable.
public enum DockMagnifyOverlayIdentity {
    public static func pinnedStateKey(
        for item: PinnedItem,
        app: AppItem?,
        folder: AppFolder?,
        isRunning: Bool,
        badge: String?,
        language: AppLanguage
    ) -> String {
        let languageCode = language.rawValue
        switch item {
        case .launcher:
            return "launcher|\(languageCode)"
        case .app(let appID):
            return "app|\(appID)|\(app?.name ?? "")|\(app?.path ?? "")|\(app?.isMissing == true ? 1 : 0)|\(isRunning ? 1 : 0)|\(badge ?? "")|\(languageCode)"
        case .folder(let folderID):
            return "folder|\(folderID.uuidString)|\(folder?.name ?? "")|\(languageCode)"
        case .trash:
            return "trash|\(languageCode)"
        case .separator:
            return "separator"
        }
    }

    public static func transientStateKey(
        appID: String,
        name: String,
        libraryApp: AppItem?,
        badge: String?,
        language: AppLanguage
    ) -> String {
        "\(appID)|\(name)|\(libraryApp?.path ?? "")|\(libraryApp?.isMissing == true ? 1 : 0)|\(badge ?? "")|\(language.rawValue)"
    }

    public static func minimizedStateKey(_ entry: MinimizedWindowEntry, language: AppLanguage) -> String {
        "\(entry.id)|\(entry.appName)|\(entry.displayTitle)|\(language.rawValue)"
    }
}
