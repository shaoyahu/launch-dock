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

    /// Owner PIDs of windows that geometrically cover a display like a full-screen window.
    /// Callers can resolve `.regular` activation policy for just these few PIDs instead of
    /// querying LaunchServices for every running application on each poll.
    public static func candidateOwnerPIDs(
        windows: [WindowSnapshot],
        displays: [ScreenGeometry],
        ownPID: Int32
    ) -> Set<Int32> {
        var pids = Set<Int32>()
        for display in displays {
            for window in windows where matchesFullscreen(window, display: display, ownPID: ownPID) {
                pids.insert(window.ownerPID)
            }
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
            for window in windows where matchesFullscreen(window, display: display, ownPID: ownPID) {
                if let ownerPIDs, !ownerPIDs.contains(window.ownerPID) { continue }
                fullscreen.insert(display.uuid)
                break
            }
        }
        return fullscreen
    }

    /// Drops windows that Accessibility positively identifies as zoomed/filled (not a native
    /// full-screen Space). A window is dropped only when every verdict matching its owner PID and
    /// frame reports `nativeFullscreen == false`; windows without matching/known verdicts stay
    /// so the geometry heuristic remains the fallback.
    public static func verifyingNativeFullscreen(
        windows: [WindowSnapshot],
        verdicts: [FullscreenWindowVerdict],
        tolerance: CGFloat = 6
    ) -> [WindowSnapshot] {
        guard !verdicts.isEmpty else { return windows }
        return windows.filter { window in
            let matches = verdicts.filter { verdict in
                verdict.ownerPID == window.ownerPID &&
                framesNear(verdict.bounds, window.bounds, tolerance: tolerance)
            }
            guard !matches.isEmpty else { return true }
            return !matches.allSatisfy { $0.nativeFullscreen == false }
        }
    }

    private static func framesNear(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance &&
        abs(a.minY - b.minY) <= tolerance &&
        abs(a.width - b.width) <= tolerance &&
        abs(a.height - b.height) <= tolerance
    }

    private static func matchesFullscreen(_ window: WindowSnapshot, display: ScreenGeometry, ownPID: Int32) -> Bool {
        let cg = display.cgFrame
        guard cg.width > 0, cg.height > 0,
              window.isOnscreen,
              window.layer == 0,
              window.ownerPID != ownPID,
              !ignoredOwners.contains(window.ownerName) else { return false }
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
}
