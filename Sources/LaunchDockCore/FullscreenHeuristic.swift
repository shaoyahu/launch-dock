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

/// Heuristic full-screen detection based on public window-list metadata.
///
/// Limitations (documented in docs/PLAN.md):
/// - A borderless window that fills the usable area can be mistaken for native full screen.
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
