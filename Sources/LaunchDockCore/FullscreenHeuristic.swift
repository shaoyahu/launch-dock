import Foundation
import CoreGraphics

public struct WindowSnapshot: Equatable, Sendable {
    public var ownerPID: Int32
    public var ownerName: String
    public var layer: Int
    /// CoreGraphics global bounds (origin top-left of the primary display).
    public var bounds: CGRect
    public var isOnscreen: Bool

    public init(ownerPID: Int32, ownerName: String, layer: Int, bounds: CGRect, isOnscreen: Bool) {
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.layer = layer
        self.bounds = bounds
        self.isOnscreen = isOnscreen
    }
}

/// Parses `CGWindowListCopyWindowInfo` dictionaries into `WindowSnapshot`s.
///
/// `kCGWindowIsOnscreen` is omitted from `.optionAll` entries for windows that are not on
/// screen — including the full-screen bar window of an auto-hidden native Dock. A missing key
/// therefore means off-screen for `.optionAll`; only `.optionOnScreenOnly` results are visible
/// by definition.
public enum WindowSnapshotParser {
    public static func snapshots(fromWindowInfo raw: [[String: Any]], onScreenOnly: Bool) -> [WindowSnapshot] {
        raw.map { item in
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let declaredOnscreen: Bool?
            if let number = item[kCGWindowIsOnscreen as String] as? NSNumber {
                declaredOnscreen = number.boolValue
            } else if let flag = item[kCGWindowIsOnscreen as String] as? Bool {
                declaredOnscreen = flag
            } else {
                declaredOnscreen = nil
            }
            let onscreen = declaredOnscreen ?? onScreenOnly
            let bounds = item[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let rect = CGRect(
                x: (bounds["X"] as? NSNumber)?.doubleValue ?? 0,
                y: (bounds["Y"] as? NSNumber)?.doubleValue ?? 0,
                width: (bounds["Width"] as? NSNumber)?.doubleValue ?? 0,
                height: (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
            )
            return WindowSnapshot(ownerPID: pid, ownerName: owner, layer: layer, bounds: rect, isOnscreen: onscreen)
        }
    }
}

/// Public Accessibility signal from a standard window's green button: it exposes the
/// full-screen-button subrole while the window is normal or zoomed/filled, and switches to the
/// zoom-button subrole only while the window is in a native full-screen Space. Missing or
/// unknown subroles stay undetermined so callers keep the geometry fallback.
public enum FullscreenButtonSignal {
    public static let fullScreenButtonSubrole = "AXFullScreenButton"
    public static let zoomButtonSubrole = "AXZoomButton"

    public static func isNativeFullscreen(subrole: String?) -> Bool? {
        guard let subrole else { return nil }
        switch subrole {
        case zoomButtonSubrole: return true
        case fullScreenButtonSubrole: return false
        default: return nil
        }
    }
}

/// Per-window Accessibility evidence collected by the app layer (top-left global coordinates).
public struct FullscreenWindowVerdict: Equatable, Sendable {
    public var ownerPID: Int32
    public var bounds: CGRect
    /// true = native full-screen Space, false = positively not fullscreen (zoomed/filled), nil = unknown.
    public var nativeFullscreen: Bool?

    public init(ownerPID: Int32, bounds: CGRect, nativeFullscreen: Bool?) {
        self.ownerPID = ownerPID
        self.bounds = bounds
        self.nativeFullscreen = nativeFullscreen
    }
}

/// Heuristic full-screen detection based on public window-list metadata, refined when
/// Accessibility is available to tell zoomed/filled windows apart from native full-screen Spaces.
///
/// Limitations (documented in docs/PLAN.md):
/// - Without Accessibility, a borderless or zoomed window that fills the usable area can still
///   be mistaken for native full screen (geometry cannot tell them apart when the native Dock
///   auto-hides).
/// - On the built-in display with a camera housing, a native full-screen window may leave a
///   small gap at the top (observed: 39pt with 38pt safe area); the heuristic allows
///   `topInset + 6pt`.
public enum FullscreenHeuristic {
    public static let ignoredOwners: Set<String> = [
        "Dock", "程序坞", "Window Server", "WindowServer", "launchd",
        "Wallpaper", "Control Center", "控制中心", "Spotlight", "聚焦",
        "菜单栏", "MenuBarAgent"
    ]

    /// Owner PIDs of windows that geometrically cover a display like a full-screen Space —
    /// either through a single window or through several sibling layer-0 windows of the same
    /// app whose union tiles the display (Chromium native full screen splits its tab strip and
    /// content into separate full-width windows, so no single window reaches the top edge).
    /// Callers can resolve `.regular` activation policy for just these few PIDs instead of
    /// querying LaunchServices for every running application on each poll.
    public static func candidateOwnerPIDs(
        windows: [WindowSnapshot],
        displays: [ScreenGeometry],
        ownPID: Int32
    ) -> Set<Int32> {
        var pids = Set<Int32>()
        for display in displays {
            pids.formUnion(fullscreenOwnerPIDs(windows: windows, display: display, ownPID: ownPID))
        }
        return pids
    }

    /// - Parameter ownerPIDs: optional allow-list of window owner PIDs (typically apps with
    ///   `.regular` activation policy). Background helpers / accessory apps are excluded so
    ///   their full-display overlays are never mistaken for a native full-screen app.
    public static func fullscreenDisplayUUIDs(
        windows: [WindowSnapshot],
        displays: [ScreenGeometry],
        ownPID: Int32,
        ownerPIDs: Set<Int32>? = nil
    ) -> Set<String> {
        var fullscreen = Set<String>()
        for display in displays {
            guard display.cgFrame.width > 0, display.cgFrame.height > 0 else { continue }
            let matching = fullscreenOwnerPIDs(windows: windows, display: display, ownPID: ownPID)
            if let ownerPIDs {
                if !matching.isDisjoint(with: ownerPIDs) { fullscreen.insert(display.uuid) }
            } else if !matching.isEmpty {
                fullscreen.insert(display.uuid)
            }
        }
        return fullscreen
    }

    /// Owner PIDs whose eligible layer-0 windows cover `display`: a single window that matches
    /// on its own, or full-width sibling windows whose vertical bands join into one continuous
    /// cover (verified by Accessibility afterwards so ordinary stacked windows get vetoed).
    private static func fullscreenOwnerPIDs(
        windows: [WindowSnapshot],
        display: ScreenGeometry,
        ownPID: Int32
    ) -> Set<Int32> {
        var byOwner: [Int32: [WindowSnapshot]] = [:]
        for window in windows where isEligible(window, ownPID: ownPID) {
            byOwner[window.ownerPID, default: []].append(window)
        }
        var result = Set<Int32>()
        for (pid, ownerWindows) in byOwner {
            if ownerWindows.contains(where: { matchesFullscreen($0, display: display) })
                || coversDisplayCollectively(ownerWindows, display: display) {
                result.insert(pid)
            }
        }
        return result
    }

    private static func isEligible(_ window: WindowSnapshot, ownPID: Int32) -> Bool {
        window.isOnscreen &&
        window.layer == 0 &&
        window.ownerPID != ownPID &&
        !ignoredOwners.contains(window.ownerName)
    }

    /// Drops windows that Accessibility positively identifies as zoomed/filled (not a native
    /// full-screen Space), unless the window still covers the menu-bar band.
    ///
    /// The green-button subrole is not reliable for every app: some custom-chrome apps (e.g.
    /// Dia) keep exposing `AXFullScreenButton` even while their window is in a genuine native
    /// full-screen Space. A zoomed/filled window stays below the menu bar, while a native
    /// full-screen window intrudes into the reserved menu-bar band (on notched displays it
    /// starts above the 40pt reservation, at 39pt; on notchless displays it reaches the top
    /// edge). A window is dropped only when every verdict matching its owner PID and frame
    /// reports `nativeFullscreen == false` AND it does not cover that band; windows without
    /// matching/known verdicts stay so the geometry heuristic remains the fallback.
    public static func verifyingNativeFullscreen(
        windows: [WindowSnapshot],
        verdicts: [FullscreenWindowVerdict],
        displays: [ScreenGeometry] = [],
        tolerance: CGFloat = 6
    ) -> [WindowSnapshot] {
        guard !verdicts.isEmpty else { return windows }
        return windows.filter { window in
            let matches = verdicts.filter { verdict in
                verdict.ownerPID == window.ownerPID &&
                framesNear(verdict.bounds, window.bounds, tolerance: tolerance)
            }
            guard !matches.isEmpty else { return true }
            let positivelyNonNative = matches.allSatisfy { $0.nativeFullscreen == false }
            guard positivelyNonNative else { return true }
            return coversMenuBarBand(window, displays: displays)
        }
    }

    /// Drops candidate windows that Accessibility places on an inactive Space.
    ///
    /// `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` keeps listing the windows of every
    /// Space as onscreen (observed on macOS 27: a full-screen app left running in its own Space
    /// still reports its full-screen-sized window after switching to the desktop, and desktop
    /// windows stay listed while another Space is active). `kAXWindowsAttribute` only lists an
    /// app's windows on the active Space of their display, so when the AX window list was read
    /// for an owner PID, any CG window of that PID whose frame does not match one of its AX
    /// windows belongs to another Space and must not mark the display as full-screen. PIDs
    /// without an AX entry keep the geometry fallback, and `exemptPIDs` (apps whose AX window
    /// list stays empty even on their active Space) are left untouched.
    public static func restrictingToActiveSpace(
        windows: [WindowSnapshot],
        axWindowsByPID: [Int32: [CGRect]],
        exemptPIDs: Set<Int32> = [],
        tolerance: CGFloat = 12
    ) -> [WindowSnapshot] {
        guard !axWindowsByPID.isEmpty else { return windows }
        return windows.filter { window in
            guard !exemptPIDs.contains(window.ownerPID),
                  let frames = axWindowsByPID[window.ownerPID] else { return true }
            return frames.contains { framesNear($0, window.bounds, tolerance: tolerance) }
        }
    }

    /// Single-display fallback when Accessibility is unavailable: the CG window list cannot be
    /// filtered by Space, but only the frontmost application can be showing on the active
    /// Space, so a full-screen-sized window owned by another app belongs to an inactive Space
    /// (e.g. a full-screen app left running in its own Space while the desktop is active).
    public static func restrictingToFrontmostApp(
        windows: [WindowSnapshot],
        frontmostPID: Int32?
    ) -> [WindowSnapshot] {
        guard let frontmostPID else { return windows }
        return windows.filter { $0.ownerPID == frontmostPID }
    }

    /// Whether `window` reaches into the menu-bar area reserved on `display`. Used only to
    /// override a stale `AXFullScreenButton` verdict: a plain zoomed/filled window sits exactly
    /// at the top of `visibleFrame`, while a native full-screen window covers at least the
    /// reserved band (1pt on notched built-in displays, 25pt on notchless external displays).
    private static func coversMenuBarBand(_ window: WindowSnapshot, displays: [ScreenGeometry]) -> Bool {
        let bounds = window.bounds
        for display in displays {
            let cg = display.cgFrame
            guard cg.width > 0, cg.height > 0 else { continue }
            guard bounds.width >= cg.width - 4,
                  bounds.minX <= cg.minX + 2,
                  bounds.maxX >= cg.maxX - 2 else { continue }
            let topGap = bounds.minY - cg.minY
            guard topGap >= -2 else { continue }
            // Covers the physical top edge (notchless full screen).
            if topGap <= 1 { return true }
            // Intrudes above the menu-bar reservation (notched full screen, 39pt vs 40pt).
            let menuBarReserved = max(0, display.frame.maxY - display.visibleFrame.maxY)
            if menuBarReserved > 0.5, topGap < menuBarReserved - 0.5 { return true }
        }
        return false
    }

    private static func framesNear(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance &&
        abs(a.minY - b.minY) <= tolerance &&
        abs(a.width - b.width) <= tolerance &&
        abs(a.height - b.height) <= tolerance
    }

    private static func matchesFullscreen(_ window: WindowSnapshot, display: ScreenGeometry) -> Bool {
        let cg = display.cgFrame
        guard cg.width > 0, cg.height > 0 else { return false }
        let allowedTopGap = display.topInset + 6
        let bounds = window.bounds
        guard bounds.width >= cg.width - 4,
              bounds.minX <= cg.minX + 2,
              bounds.maxX >= cg.maxX - 2,
              bounds.maxY >= cg.maxY - 4,
              bounds.height >= cg.height - allowedTopGap - 4 else { return false }
        let topGap = bounds.minY - cg.minY
        return topGap >= -2 && topGap <= allowedTopGap
    }

    /// Whether the owner's full-width layer-0 windows tile `display` continuously from within
    /// the allowed top gap down to the display's bottom edge. Chromium native full screen keeps
    /// its tab strip in sibling full-width layer-0 windows above the content window (observed:
    /// tab strip at y=39..86 and content at y=86..1169 on a 1800x1169 built-in display), so the
    /// content window on its own leaves an ~86pt top gap and fails the single-window geometry.
    private static func coversDisplayCollectively(_ windows: [WindowSnapshot], display: ScreenGeometry) -> Bool {
        let cg = display.cgFrame
        guard cg.width > 0, cg.height > 0 else { return false }
        let allowedTopGap = display.topInset + 6
        var bands: [(minY: CGFloat, maxY: CGFloat)] = []
        for window in windows {
            let bounds = window.bounds
            guard bounds.width >= cg.width - 4,
                  bounds.minX <= cg.minX + 2,
                  bounds.maxX >= cg.maxX - 2 else { continue }
            let minY = max(bounds.minY, cg.minY)
            let maxY = min(bounds.maxY, cg.maxY)
            guard maxY - minY > 1 else { continue }
            bands.append((minY, maxY))
        }
        guard let first = bands.min(by: { $0.minY < $1.minY }),
              first.minY - cg.minY <= allowedTopGap else { return false }
        var coveredUntil = first.maxY
        for band in bands.sorted(by: { $0.minY < $1.minY }) where band.maxY > coveredUntil {
            if band.minY > coveredUntil + 2 { return false }
            coveredUntil = band.maxY
        }
        return coveredUntil >= cg.maxY - 4
    }
}
