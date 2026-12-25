import Foundation
import CoreGraphics

public struct ScreenGeometry: Equatable, Sendable {
    public var uuid: String
    public var name: String
    /// AppKit screen frame (origin bottom-left of the primary display).
    public var frame: CGRect
    /// AppKit visible frame (excludes menu bar and a visible Dock).
    public var visibleFrame: CGRect
    public var safeAreaTop: CGFloat
    public var isBuiltin: Bool
    public var isPrimary: Bool
    /// CoreGraphics display bounds (origin top-left of the primary display).
    public var cgFrame: CGRect

    public init(
        uuid: String,
        name: String,
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat,
        isBuiltin: Bool,
        isPrimary: Bool,
        cgFrame: CGRect
    ) {
        self.uuid = uuid
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.isBuiltin = isBuiltin
        self.isPrimary = isPrimary
        self.cgFrame = cgFrame
    }

    /// Top area occupied by the menu bar / camera housing that the dock should avoid.
    public var topInset: CGFloat {
        max(0, frame.maxY - visibleFrame.maxY, safeAreaTop)
    }
}

public struct NativeDockPrefs: Equatable, Sendable {
    public var autohide: Bool
    public var orientation: Edge
    public var tilesize: CGFloat
    public var magnification: Bool
    public var largesize: CGFloat

    public static let defaults = NativeDockPrefs(
        autohide: false,
        orientation: .bottom,
        tilesize: 48,
        magnification: false,
        largesize: 80
    )

    public init(autohide: Bool, orientation: Edge, tilesize: CGFloat, magnification: Bool, largesize: CGFloat) {
        self.autohide = autohide
        self.orientation = orientation
        self.tilesize = tilesize
        self.magnification = magnification
        self.largesize = largesize
    }
}

public struct NativeDockFootprint: Equatable, Sendable {
    public var edge: Edge
    public var thickness: CGFloat
    public var estimated: Bool
    public var measuredVisible: Bool

    public init(edge: Edge, thickness: CGFloat, estimated: Bool, measuredVisible: Bool) {
        self.edge = edge
        self.thickness = thickness
        self.estimated = estimated
        self.measuredVisible = measuredVisible
    }
}

public enum NativeDockCalculator {
    /// The system Dock can only sit on bottom/left/right in current macOS versions.
    public static func normalizedOrientation(_ raw: String?) -> Edge {
        switch raw?.lowercased() {
        case "left": return .left
        case "right": return .right
        default: return .bottom
        }
    }

    public static func estimatedThickness(for prefs: NativeDockPrefs) -> CGFloat {
        let base = max(0, prefs.tilesize) + 20
        let magnificationExtra = prefs.magnification ? max(0, prefs.largesize - prefs.tilesize) * 0.5 : 0
        return base + magnificationExtra
    }

    /// Returns the native Dock space to reserve on this screen/edge.
    ///
    /// - When the Dock is not auto-hidden, its thickness is measured from `visibleFrame`.
    /// - When it is auto-hidden, nothing is reserved while it is hidden (so LaunchDock can sit
    ///   flush with the screen edge); once the pointer reveals the Dock, `autohideRevealed` is
    ///   true and the estimated thickness is reserved on the primary display so LaunchDock moves
    ///   clear of the revealed Dock.
    public static func footprint(
        for screen: ScreenGeometry,
        prefs: NativeDockPrefs,
        autohideRevealed: Bool = false
    ) -> NativeDockFootprint? {
        let orientation: Edge = prefs.orientation == .top ? .bottom : prefs.orientation
        let leftInset = max(0, screen.visibleFrame.minX - screen.frame.minX)
        let rightInset = max(0, screen.frame.maxX - screen.visibleFrame.maxX)
        let bottomInset = max(0, screen.visibleFrame.minY - screen.frame.minY)

        let measured: CGFloat
        switch orientation {
        case .left: measured = leftInset
        case .right: measured = rightInset
        case .bottom, .top: measured = bottomInset
        }

        if !prefs.autohide {
            if measured > 1 {
                return NativeDockFootprint(edge: orientation, thickness: measured, estimated: false, measuredVisible: true)
            }
            return nil
        }

        // Auto-hidden Dock: hidden means no reserved band at all; only while revealed do we
        // reserve the estimated thickness (on the primary display hosting the system Dock).
        guard autohideRevealed else { return nil }
        guard screen.isPrimary else { return nil }
        let estimate = estimatedThickness(for: prefs)
        guard estimate > 0 else { return nil }
        return NativeDockFootprint(edge: orientation, thickness: estimate, estimated: true, measuredVisible: false)
    }
}

/// Public-API pointer heuristic for an auto-hidden native Dock: the Dock reveals when the pointer
/// reaches its screen edge and stays visible while the pointer is inside its edge band.
public enum NativeDockReveal {
    /// Thickness of the physical edge trigger strip that reveals an auto-hidden Dock.
    public static let edgeTriggerThickness: CGFloat = 4

    public static func orientation(of prefs: NativeDockPrefs) -> Edge {
        prefs.orientation == .top ? .bottom : prefs.orientation
    }

    public static func triggerRect(for screen: ScreenGeometry, prefs: NativeDockPrefs) -> CGRect? {
        guard screen.isPrimary else { return nil }
        let frame = screen.frame
        switch orientation(of: prefs) {
        case .left:
            return CGRect(x: frame.minX, y: frame.minY, width: edgeTriggerThickness, height: frame.height)
        case .right:
            return CGRect(x: frame.maxX - edgeTriggerThickness, y: frame.minY, width: edgeTriggerThickness, height: frame.height)
        case .bottom:
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: edgeTriggerThickness)
        case .top:
            return CGRect(x: frame.minX, y: frame.maxY - edgeTriggerThickness, width: frame.width, height: edgeTriggerThickness)
        }
    }

    /// Band the pointer may move into after the Dock is revealed without hiding it.
    public static func holdRect(for screen: ScreenGeometry, prefs: NativeDockPrefs) -> CGRect? {
        guard screen.isPrimary else { return nil }
        let thickness = max(edgeTriggerThickness, NativeDockCalculator.estimatedThickness(for: prefs))
        let frame = screen.frame
        switch orientation(of: prefs) {
        case .left:
            return CGRect(x: frame.minX, y: frame.minY, width: thickness, height: frame.height)
        case .right:
            return CGRect(x: frame.maxX - thickness, y: frame.minY, width: thickness, height: frame.height)
        case .bottom:
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
        case .top:
            return CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
        }
    }

    /// Pointer touches the Dock's physical edge: a hidden auto-hide Dock would start revealing.
    public static func shouldReveal(pointer: CGPoint, screen: ScreenGeometry, prefs: NativeDockPrefs) -> Bool {
        guard prefs.autohide else { return false }
        return triggerRect(for: screen, prefs: prefs)?.contains(pointer) ?? false
    }

    /// Pointer is still at the edge or inside the revealed Dock band: keep it revealed.
    public static func shouldHold(pointer: CGPoint, screen: ScreenGeometry, prefs: NativeDockPrefs) -> Bool {
        guard prefs.autohide else { return false }
        if triggerRect(for: screen, prefs: prefs)?.contains(pointer) == true { return true }
        return holdRect(for: screen, prefs: prefs)?.contains(pointer) ?? false
    }
}

/// Pure decision policy for the auto-hidden native Dock reveal state.
///
/// Real observation (`NativeDockWindowProbe`) is authoritative whenever available. Pointer
/// contact alone never reveals: if observation is unavailable, a currently hidden Dock stays
/// hidden, while a previously confirmed revealed state is kept only while the pointer remains in
/// the Dock band.
public enum NativeDockRevealPolicy {
    /// - Parameters:
    ///   - observed: real Dock reveal state, or nil when observation is unavailable
    ///   - currentRevealed: last confirmed state
    ///   - atEdge: pointer is in the physical Dock edge trigger (kept for callers/tests; it cannot
    ///     reveal on its own)
    ///   - pointerInBand: pointer is inside the revealed Dock band
    /// - Returns: the next revealed state, or nil when the caller should release a previously
    ///   confirmed revealed state after its hide delay (observation unavailable + pointer left).
    public static func resolve(
        observed: Bool?,
        currentRevealed: Bool,
        atEdge: Bool,
        pointerInBand: Bool
    ) -> Bool? {
        if let observed { return observed }
        guard currentRevealed else { return false }
        return pointerInBand ? true : nil
    }
}

/// Public-API observation of the real native Dock reveal state for an auto-hidden Dock.
///
/// The Dock's full-screen bar window stays listed in `.optionAll` window snapshots while hidden
/// with `isOnscreen == false`, and flips to `true` only once the Dock actually starts revealing.
/// Callers use this signal so LaunchDock waits for the real Dock instead of moving up on pointer
/// proximity alone.
public enum NativeDockWindowProbe {
    /// Window layer of the Dock's full-screen bar window.
    public static let dockWindowLayer = 20

    /// Window-list evidence. Returns nil when no Dock bar window covering `screen` is listed
    /// (caller may keep its last confirmed state rather than guessing).
    public static func revealed(
        windows: [WindowSnapshot],
        dockPID: Int32?,
        screen: ScreenGeometry
    ) -> Bool? {
        guard let dockPID, dockPID > 0 else { return nil }
        let screenRect = screen.cgFrame
        guard screenRect.width > 0, screenRect.height > 0 else { return nil }
        let matching = windows.filter { window in
            window.ownerPID == dockPID &&
            window.layer == dockWindowLayer &&
            window.bounds.width >= screenRect.width - 4 &&
            window.bounds.height >= screenRect.height - 4 &&
            window.bounds.minX <= screenRect.minX + 2 &&
            window.bounds.maxX >= screenRect.maxX - 2 &&
            window.bounds.minY <= screenRect.minY + 2 &&
            window.bounds.maxY >= screenRect.maxY - 2
        }
        guard !matching.isEmpty else { return nil }
        return matching.contains { $0.isOnscreen }
    }
}

public struct DockLayout: Equatable, Sendable {
    public var triggerFrame: CGRect
    public var stripFrame: CGRect
    public var panelFrame: CGRect
    /// Area of the screen not occupied by the menu bar or the native Dock band (AppKit coordinates).
    /// Strip and panel always stay inside this rect: the native Dock band is never intruded on,
    /// on any edge (same-edge coexistence and cross-edge, e.g. system Dock at the bottom with a
    /// LaunchDock on the left).
    public var workFrame: CGRect
    /// Total distance from the physical screen edge to the dock/strip/panel.
    public var edgeOffset: CGFloat
    public var reservedNativeThickness: CGFloat
    public var topInset: CGFloat
    public var stripThickness: CGFloat
}

// MARK: - Collapsed strip content metrics

/// Intrinsic size of a dock's collapsed strip, derived from its pinned items and appearance.
public struct DockStripMetrics: Equatable, Sendable {
    /// Desired strip length along the dock edge, including content padding on both ends.
    public var length: CGFloat
    /// Strip thickness across the dock edge, including content padding on both sides.
    public var thickness: CGFloat

    public init(length: CGFloat, thickness: CGFloat) {
        self.length = length
        self.thickness = thickness
    }
}

/// One collapsed-strip cell footprint along and across the dock axis.
public struct DockStripSegment: Equatable, Sendable {
    public var along: CGFloat
    public var cross: CGFloat
    /// Separators and mirror dividers stay fixed; tiles scale under pointer magnification.
    public var magnifies: Bool

    public init(along: CGFloat, cross: CGFloat, magnifies: Bool = true) {
        self.along = along
        self.cross = cross
        self.magnifies = magnifies
    }
}

public enum DockStripCalculator {
    /// Padding between strip content and the pill edge (matches `DockStripView`'s `.padding`).
    public static let padding: CGFloat = 12
    public static let cornerRadius: CGFloat = 26
    public static let minThickness: CGFloat = 64
    public static let minLength: CGFloat = 64
    /// Extra breathing room beyond icon/label content plus padding (keeps strip thickness
    /// identical to the previous `max(64, iconSize + 28)` when labels are hidden).
    public static let thicknessExtra: CGFloat = 4
    public static let separatorCrossLength: CGFloat = 32
    public static let separatorLine: CGFloat = 1
    /// Axial extent of a separator's invisible grab area (the visual line stays 1pt).
    /// Large enough to grab and drag it directly in the strip.
    public static let separatorGrabLength: CGFloat = 16
    /// Label metrics mirrored from `DockStripView` (`AppTileView` / folder item).
    /// Line heights measured with `NSHostingView` on macOS for `.system(size: 12/10, weight: .medium)`.
    public static let appLabelGap: CGFloat = 6
    public static let appLabelHeight: CGFloat = 15
    public static let appLabelMinWidth: CGFloat = 88
    public static let folderLabelGap: CGFloat = 4
    public static let folderLabelHeight: CGFloat = 13
    public static let folderLabelExtraWidth: CGFloat = 18

    public static func metrics(
        for dock: DockConfig,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> DockStripMetrics {
        metrics(
            edge: dock.edge,
            iconSize: CGFloat(dock.appearance.iconSize),
            spacing: CGFloat(dock.appearance.spacing),
            showLabels: dock.appearance.showLabels,
            pinned: dock.pinned,
            mirroredWindowCount: mirroredWindowCount,
            transientAppCount: transientAppCount,
            stripHeight: CGFloat(dock.appearance.stripHeight)
        )
    }

    /// Mirrored minimized-window tiles follow the dock's `showLabels` setting, just like pinned
    /// app/folder tiles: with labels off they occupy exactly the icon's footprint, so mirroring a
    /// minimized window does not change the strip thickness (nor the window-avoidance band).
    /// With labels on they carry a window title (folder-like label metrics), because the title is
    /// what distinguishes two windows of the same app without thumbnails.
    ///
    /// `stripHeight` is the requested outer thickness of the collapsed strip. Content that needs
    /// more room (larger icons or labels) still grows the strip; 0 keeps the content-sized default.
    /// Cell footprints in strip order (pinned items, transient running apps, optional mirror
    /// divider, mirrored windows). Shared by metrics, rendering and pointer magnification so
    /// layout stays in lockstep.
    public static func segments(
        edge: Edge,
        iconSize: CGFloat,
        showLabels: Bool,
        pinned: [PinnedItem],
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> [DockStripSegment] {
        let icon = max(0, iconSize)
        let vertical = edge.isVertical
        let transientCount = max(0, transientAppCount)
        var segments: [DockStripSegment] = []
        segments.reserveCapacity(pinned.count + transientCount + max(0, mirroredWindowCount) + 1)

        for item in pinned {
            switch item {
            case .launcher:
                segments.append(DockStripSegment(along: icon, cross: icon))
            case .separator:
                // A hairline centered in a 16pt grab area along the dock's axis, 32pt across it.
                segments.append(DockStripSegment(along: separatorGrabLength, cross: separatorCrossLength, magnifies: false))
            case .app, .trash:
                let labelLength = appLabelGap + appLabelHeight
                let labelCross = max(icon, appLabelMinWidth)
                if vertical {
                    segments.append(DockStripSegment(
                        along: icon + (showLabels ? labelLength : 0),
                        cross: showLabels ? labelCross : icon
                    ))
                } else {
                    segments.append(DockStripSegment(
                        along: showLabels ? labelCross : icon,
                        cross: icon + (showLabels ? labelLength : 0)
                    ))
                }
            case .folder:
                let labelLength = folderLabelGap + folderLabelHeight
                let labelCross = icon + folderLabelExtraWidth
                if vertical {
                    segments.append(DockStripSegment(
                        along: icon + (showLabels ? labelLength : 0),
                        cross: showLabels ? labelCross : icon
                    ))
                } else {
                    segments.append(DockStripSegment(
                        along: showLabels ? labelCross : icon,
                        cross: icon + (showLabels ? labelLength : 0)
                    ))
                }
            }
        }

        if transientCount > 0 {
            // Running apps not pinned to this dock use the same footprint as pinned app tiles.
            let labelLength = appLabelGap + appLabelHeight
            let labelCross = max(icon, appLabelMinWidth)
            for _ in 0..<transientCount {
                if vertical {
                    segments.append(DockStripSegment(
                        along: icon + (showLabels ? labelLength : 0),
                        cross: showLabels ? labelCross : icon
                    ))
                } else {
                    segments.append(DockStripSegment(
                        along: showLabels ? labelCross : icon,
                        cross: icon + (showLabels ? labelLength : 0)
                    ))
                }
            }
        }

        let mirrorCount = max(0, mirroredWindowCount)
        if mirrorCount > 0 {
            if !pinned.isEmpty || transientCount > 0 {
                // Decorative hairline (same extent as the draggable separator's grab slot)
                // separating pinned/transient apps from mirrored windows.
                segments.append(DockStripSegment(along: separatorGrabLength, cross: separatorCrossLength, magnifies: false))
            }
            let labelLength = folderLabelGap + folderLabelHeight
            let labelCross = icon + folderLabelExtraWidth
            let along: CGFloat
            let cross: CGFloat
            if vertical {
                along = icon + (showLabels ? labelLength : 0)
                cross = showLabels ? labelCross : icon
            } else {
                along = showLabels ? labelCross : icon
                cross = icon + (showLabels ? labelLength : 0)
            }
            for _ in 0..<mirrorCount {
                segments.append(DockStripSegment(along: along, cross: cross))
            }
        }
        return segments
    }

    public static func segments(
        for dock: DockConfig,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> [DockStripSegment] {
        segments(
            edge: dock.edge,
            iconSize: CGFloat(dock.appearance.iconSize),
            showLabels: dock.appearance.showLabels,
            pinned: dock.pinned,
            mirroredWindowCount: mirroredWindowCount,
            transientAppCount: transientAppCount
        )
    }

    public static func metrics(
        edge: Edge,
        iconSize: CGFloat,
        spacing: CGFloat,
        showLabels: Bool,
        pinned: [PinnedItem],
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0,
        stripHeight: CGFloat = 0
    ) -> DockStripMetrics {
        let icon = max(0, iconSize)
        let segments = segments(
            edge: edge,
            iconSize: iconSize,
            showLabels: showLabels,
            pinned: pinned,
            mirroredWindowCount: mirroredWindowCount,
            transientAppCount: transientAppCount
        )

        let contentLength = segments.reduce(0) { $0 + $1.along }
        let maxCross = segments.map(\.cross).max() ?? 0
        let gap = max(0, spacing)
        let gapsLength = segments.count > 1 ? gap * CGFloat(segments.count - 1) : 0

        let naturalLength = contentLength + gapsLength + 2 * padding
        let length = max(naturalLength, max(minLength, icon + 2 * padding))
        let contentThickness = maxCross + 2 * padding + thicknessExtra
        let requestedThickness = stripHeight.isFinite ? max(0, stripHeight) : 0
        let thickness = max(minThickness, contentThickness, requestedThickness)
        return DockStripMetrics(length: length, thickness: thickness)
    }
}

/// Decides how the native Dock affects LaunchDock's layout.
///
/// A genuine fullscreen Space hides the system Dock, and LaunchDock's experimental deep-hide
/// removes it from the desktop too. In both cases the Dock's band must be ignored even when
/// `visibleFrame` still reports the old Dock inset (some systems do not refresh `visibleFrame`
/// after an auto-hide / deep-hide restart), which would otherwise keep the dock away from the
/// screen edge. Pass the actually-applied deep-hide state so a failed enable keeps respecting a
/// still-visible Dock. LaunchDock's own reserved workspace band remains tied to the desktop
/// Space only: a fullscreen Space hides it, deep-hide does not.
public enum NativeDockBandPolicy {
    public static func ignoresNativeDockBand(fullscreen: Bool, deepHide: Bool) -> Bool {
        fullscreen || deepHide
    }

    public static func reservesOwnBand(fullscreen: Bool, autoHide: Bool) -> Bool {
        !fullscreen && !autoHide
    }
}

public enum DockLayoutCalculator {
    public static let nativeDockGap: CGFloat = 8
    public static let triggerThickness: CGFloat = 4
    public static let panelWidthDefault: CGFloat = 580
    public static let panelHeightDefault: CGFloat = 440
    /// Minimum distance kept between a strip end and the edge of the usable work area on the
    /// dock's axis. A content-sized strip grows until this breathing margin, then scrolls.
    public static let stripEndMargin: CGFloat = 40

    /// - Parameter nativeDockHidden: true when the native Dock occupies no screen area, either
    ///   because a genuine fullscreen Space hides it or because LaunchDock deep-hid it. The
    ///   native Dock band is then ignored entirely and the usable area expands to the full
    ///   screen minus the menu-bar/notch inset, matching native apps going edge-to-edge in
    ///   fullscreen. On a normal desktop with the native Dock visible it stays false so the Dock
    ///   band is always respected.
    public static func layout(
        screen: ScreenGeometry,
        dock: DockConfig,
        nativeFootprint: NativeDockFootprint?,
        nativeDockHidden: Bool = false,
        mirroredWindowCount: Int = 0,
        transientAppCount: Int = 0
    ) -> DockLayout {
        layout(
            screen: screen,
            edge: dock.edge,
            strip: DockStripCalculator.metrics(
                for: dock,
                mirroredWindowCount: mirroredWindowCount,
                transientAppCount: transientAppCount
            ),
            edgeMargin: CGFloat(dock.appearance.edgeMargin),
            nativeFootprint: nativeFootprint,
            nativeDockHidden: nativeDockHidden,
            panelWidth: CGFloat(dock.appearance.panelWidth),
            panelHeight: CGFloat(dock.appearance.panelHeight)
        )
    }

    public static func layout(
        screen: ScreenGeometry,
        edge: Edge,
        iconSize: CGFloat,
        edgeMargin: CGFloat,
        nativeFootprint: NativeDockFootprint?,
        nativeDockHidden: Bool = false,
        pinned: [PinnedItem] = [.launcher],
        spacing: CGFloat = 10,
        showLabels: Bool = false
    ) -> DockLayout {
        layout(
            screen: screen,
            edge: edge,
            strip: DockStripCalculator.metrics(
                edge: edge,
                iconSize: iconSize,
                spacing: spacing,
                showLabels: showLabels,
                pinned: pinned
            ),
            edgeMargin: edgeMargin,
            nativeFootprint: nativeFootprint,
            nativeDockHidden: nativeDockHidden
        )
    }

    public static func layout(
        screen: ScreenGeometry,
        edge: Edge,
        strip metrics: DockStripMetrics,
        edgeMargin: CGFloat,
        nativeFootprint: NativeDockFootprint?,
        nativeDockHidden: Bool = false,
        panelWidth: CGFloat = panelWidthDefault,
        panelHeight: CGFloat = panelHeightDefault
    ) -> DockLayout {
        let frame = screen.frame
        let topInset = screen.topInset
        let usableHeight = max(0, frame.height - topInset)
        let margin = max(0, edgeMargin)
        let gap = nativeDockGap

        // Usable area: start from visibleFrame (menu bar and a visible native Dock are already
        // excluded there) and carve out the native Dock footprint on ANY edge. This matters
        // when the native Dock auto-hides (visibleFrame does not contain its estimated band)
        // and when the native Dock is on a different edge than this LaunchDock.
        var work: CGRect
        if nativeDockHidden {
            work = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: usableHeight)
        } else {
            work = screen.visibleFrame.intersection(frame)
            if work.isNull || work.width < 1 || work.height < 1 {
                work = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: usableHeight)
            }
        }
        if !nativeDockHidden, let footprint = nativeFootprint, footprint.thickness > 0 {
            switch footprint.edge {
            case .bottom:
                let limit = min(frame.maxY, frame.minY + footprint.thickness)
                if work.minY < limit {
                    let maxY = work.maxY
                    work.origin.y = limit
                    work.size.height = max(0, maxY - limit)
                }
            case .top:
                let limit = max(frame.minY, frame.maxY - footprint.thickness)
                if work.maxY > limit {
                    work.size.height = max(0, limit - work.minY)
                }
            case .left:
                let limit = min(frame.maxX, frame.minX + footprint.thickness)
                if work.minX < limit {
                    let maxX = work.maxX
                    work.origin.x = limit
                    work.size.width = max(0, maxX - limit)
                }
            case .right:
                let limit = max(frame.minX, frame.maxX - footprint.thickness)
                if work.maxX > limit {
                    work.size.width = max(0, limit - work.minX)
                }
            }
        }
        if work.width < 1 || work.height < 1 {
            // Degenerate/oversized footprint: never collapse; fall back to visibleFrame/frame.
            let fallback = nativeDockHidden ? CGRect.null : screen.visibleFrame.intersection(frame)
            work = (fallback.isNull || fallback.width < 1 || fallback.height < 1)
                ? CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: usableHeight)
                : fallback
        }

        let effectiveFootprint = nativeDockHidden ? nil : nativeFootprint
        let sameEdgeFootprint = effectiveFootprint.flatMap { $0.edge == edge && $0.thickness > 0 ? $0 : nil }
        let reserved = sameEdgeFootprint?.thickness ?? 0
        // 8pt breathing gap only when sharing the physical edge with the native Dock, plus the
        // user's per-dock margin. Cross-edge avoidance comes solely from the work rect.
        let localGap = margin + (sameEdgeFootprint != nil ? gap : 0)
        let stripThickness = metrics.thickness

        var trigger = CGRect.zero
        var strip = CGRect.zero
        var panel = CGRect.zero
        var edgeOffset: CGFloat = 0

        switch edge {
        case .left:
            trigger = CGRect(x: frame.minX, y: frame.minY, width: triggerThickness, height: usableHeight)
            let length = fittedStripLength(desired: metrics.length, available: work.height)
            let x = work.minX + localGap
            strip = CGRect(
                x: x,
                y: work.minY + (work.height - length) / 2,
                width: stripThickness,
                height: length
            )
            let maxPanelWidth = max(240, work.width - localGap - 20)
            let resolvedPanelWidth = min(max(240, panelWidth), maxPanelWidth)
            panel = CGRect(x: x, y: work.minY, width: resolvedPanelWidth, height: work.height)
            edgeOffset = x - frame.minX

        case .right:
            trigger = CGRect(x: frame.maxX - triggerThickness, y: frame.minY, width: triggerThickness, height: usableHeight)
            let length = fittedStripLength(desired: metrics.length, available: work.height)
            let trailing = work.maxX - localGap
            strip = CGRect(
                x: trailing - stripThickness,
                y: work.minY + (work.height - length) / 2,
                width: stripThickness,
                height: length
            )
            let maxPanelWidth = max(240, work.width - localGap - 20)
            let resolvedPanelWidth = min(max(240, panelWidth), maxPanelWidth)
            panel = CGRect(x: trailing - resolvedPanelWidth, y: work.minY, width: resolvedPanelWidth, height: work.height)
            edgeOffset = frame.maxX - trailing

        case .bottom:
            trigger = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: triggerThickness)
            let length = fittedStripLength(desired: metrics.length, available: work.width)
            let y = work.minY + localGap
            strip = CGRect(
                x: work.minX + (work.width - length) / 2,
                y: y,
                width: length,
                height: stripThickness
            )
            let maxPanelHeight = max(160, work.height - localGap - 20)
            let resolvedPanelHeight = min(max(160, panelHeight), maxPanelHeight)
            panel = CGRect(x: work.minX, y: y, width: work.width, height: resolvedPanelHeight)
            edgeOffset = y - frame.minY

        case .top:
            trigger = CGRect(x: frame.minX, y: frame.maxY - triggerThickness, width: frame.width, height: triggerThickness)
            let length = fittedStripLength(desired: metrics.length, available: work.width)
            let top = work.maxY - localGap
            strip = CGRect(
                x: work.minX + (work.width - length) / 2,
                y: top - stripThickness,
                width: length,
                height: stripThickness
            )
            let maxPanelHeight = max(160, work.height - localGap - 20)
            let resolvedPanelHeight = min(max(160, panelHeight), maxPanelHeight)
            panel = CGRect(x: work.minX, y: top - resolvedPanelHeight, width: work.width, height: resolvedPanelHeight)
            edgeOffset = frame.maxY - top
        }

        return DockLayout(
            triggerFrame: trigger,
            stripFrame: strip,
            panelFrame: panel,
            workFrame: work,
            edgeOffset: edgeOffset,
            reservedNativeThickness: reserved,
            topInset: topInset,
            stripThickness: stripThickness
        )
    }

    /// Content-sized strip length clamped to the work area on the dock's axis. Keeps a
    /// breathing margin at both ends so the pill's rounded corners never touch the screen or
    /// native Dock band; anything longer than the clamp scrolls inside the strip.
    private static func fittedStripLength(desired: CGFloat, available: CGFloat) -> CGFloat {
        let safeDesired = max(0, desired)
        let safeAvailable = max(0, available)
        let edgeLimited = safeAvailable - 2 * stripEndMargin
        if edgeLimited > 0 {
            return min(safeDesired, edgeLimited)
        }
        return min(safeDesired, safeAvailable)
    }
}
