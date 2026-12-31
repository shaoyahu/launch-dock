import Foundation
import CoreGraphics

// MARK: - Reserved edge bands

/// One edge band reserved by a LaunchDock on its display.
/// All coordinates are AppKit global coordinates (origin at the bottom-left of the primary display).
public struct ReservedBand: Equatable, Sendable {
    public var edge: Edge
    /// Inner boundary of the band:
    /// - `.left`: windows must keep `minX >= boundary`
    /// - `.right`: windows must keep `maxX <= boundary`
    /// - `.bottom`: windows must keep `minY >= boundary`
    /// - `.top`: windows must keep `maxY <= boundary`
    public var boundary: CGFloat

    public init(edge: Edge, boundary: CGFloat) {
        self.edge = edge
        self.boundary = boundary
    }
}

public enum SpaceReservationBuilder {
    /// The reserved band runs from the physical screen edge to the far side of the collapsed strip
    /// (matching the native Dock's "dock row" workspace reservation, but owned by LaunchDock).
    public static func band(edge: Edge, layout: DockLayout) -> ReservedBand {
        switch edge {
        case .left:
            return ReservedBand(edge: .left, boundary: layout.stripFrame.maxX)
        case .right:
            return ReservedBand(edge: .right, boundary: layout.stripFrame.minX)
        case .bottom:
            return ReservedBand(edge: .bottom, boundary: layout.stripFrame.maxY)
        case .top:
            return ReservedBand(edge: .top, boundary: layout.stripFrame.minY)
        }
    }
}

// MARK: - Planner

public struct WindowAvoidanceLimits: Equatable, Sendable {
    public var minWidth: CGFloat
    public var minHeight: CGFloat

    public init(minWidth: CGFloat = 120, minHeight: CGFloat = 80) {
        self.minWidth = max(1, minWidth)
        self.minHeight = max(1, minHeight)
    }
}

public struct WindowAvoidanceDisplay: Equatable, Sendable {
    public var displayUUID: String
    /// Screen frame in AppKit global coordinates.
    public var frame: CGRect
    public var visibleFrame: CGRect
    /// Bands to enforce on this display (empty when the display is in a fullscreen Space).
    public var bands: [ReservedBand]

    public init(displayUUID: String, frame: CGRect, visibleFrame: CGRect, bands: [ReservedBand]) {
        self.displayUUID = displayUUID
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.bands = bands
    }
}

/// Pure frame arithmetic: keeps a window frame outside LaunchDock's reserved edge bands.
///
/// Semantics (AppKit coordinates):
/// - A **resize / zoom** that crosses a band is pushed back by shrinking the side that entered
///   the band while keeping the opposite edge fixed (e.g. dragging the bottom edge down keeps the
///   top edge, exactly like the native Dock prevents resizing into its row).
/// - If shrinking would go below the minimum size, the window is pushed out of the band instead.
/// - Opposing bands (top + bottom, left + right) are solved against the remaining interval; when
///   the app's minimum size does not fit, the lower/left band wins so results stay deterministic.
///
/// Pure moves (same size, only origin changed) never reach the planner: `WindowAvoidanceEngine`
/// treats a window the user dragged as deliberately placed, remembers that placement and leaves
/// it alone until the window's size changes again.
public enum WindowAvoidancePlanner {
    public static let tolerance: CGFloat = 0.5

    public static func dominantDisplayIndex(for frame: CGRect, displayFrames: [CGRect]) -> Int? {
        var bestIndex: Int?
        var bestArea: CGFloat = 0
        for (index, displayFrame) in displayFrames.enumerated() {
            let intersection = displayFrame.intersection(frame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        if let bestIndex { return bestIndex }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return displayFrames.firstIndex { $0.contains(center) }
    }

    public static func adjustedFrame(
        windowFrame: CGRect,
        bands: [ReservedBand],
        displayBounds: CGRect? = nil,
        limits: WindowAvoidanceLimits = WindowAvoidanceLimits()
    ) -> CGRect? {
        guard !bands.isEmpty, windowFrame.width > 0, windowFrame.height > 0 else { return nil }

        let bottom = bands.filter { $0.edge == .bottom }.map(\.boundary).max()
        let top = bands.filter { $0.edge == .top }.map(\.boundary).min()
        let left = bands.filter { $0.edge == .left }.map(\.boundary).max()
        let right = bands.filter { $0.edge == .right }.map(\.boundary).min()

        // Display bounds join an axis only when a band on that axis actually affects the
        // window (it overlaps the band) or when the window is already overflowing the display
        // while such a band exists. Windows unrelated to any band are left untouched.
        let horizontalActive: Bool = {
            guard left != nil || right != nil else { return false }
            if let left, windowFrame.minX < left - tolerance { return true }
            if let right, windowFrame.maxX > right + tolerance { return true }
            if let bounds = displayBounds {
                if windowFrame.minX < bounds.minX - tolerance || windowFrame.maxX > bounds.maxX + tolerance {
                    return true
                }
            }
            return false
        }()
        let verticalActive: Bool = {
            guard bottom != nil || top != nil else { return false }
            if let bottom, windowFrame.minY < bottom - tolerance { return true }
            if let top, windowFrame.maxY > top + tolerance { return true }
            if let bounds = displayBounds {
                if windowFrame.minY < bounds.minY - tolerance || windowFrame.maxY > bounds.maxY + tolerance {
                    return true
                }
            }
            return false
        }()

        // The display edge on the far side of a band only joins when the window cannot fit in
        // the band-free span anyway (wider/taller than the work area). A normal window dragged
        // off that edge toward a neighbouring display must be left free to cross.
        let lowerX: CGFloat?
        let upperX: CGFloat?
        if horizontalActive {
            var lo = maxOptional(left, displayBounds?.minX)
            var hi = minOptional(right, displayBounds?.maxX)
            if left == nil, let dMin = displayBounds?.minX, let hi,
               windowFrame.width <= hi - dMin + tolerance {
                lo = nil
            }
            if right == nil, let dMax = displayBounds?.maxX, let lo,
               windowFrame.width <= dMax - lo + tolerance {
                hi = nil
            }
            lowerX = lo
            upperX = hi
        } else {
            lowerX = nil
            upperX = nil
        }

        let lowerY: CGFloat?
        let upperY: CGFloat?
        if verticalActive {
            var lo = maxOptional(bottom, displayBounds?.minY)
            var hi = minOptional(top, displayBounds?.maxY)
            if bottom == nil, let dMin = displayBounds?.minY, let hi,
               windowFrame.height <= hi - dMin + tolerance {
                lo = nil
            }
            if top == nil, let dMax = displayBounds?.maxY, let lo,
               windowFrame.height <= dMax - lo + tolerance {
                hi = nil
            }
            lowerY = lo
            upperY = hi
        } else {
            lowerY = nil
            upperY = nil
        }

        let vertical = fitAxis(
            origin: windowFrame.minY,
            length: windowFrame.height,
            lower: lowerY,
            upper: upperY,
            minimum: limits.minHeight
        )
        let horizontal = fitAxis(
            origin: windowFrame.minX,
            length: windowFrame.width,
            lower: lowerX,
            upper: upperX,
            minimum: limits.minWidth
        )

        let target = CGRect(
            x: horizontal.origin,
            y: vertical.origin,
            width: horizontal.length,
            height: vertical.length
        )
        if abs(target.minX - windowFrame.minX) < tolerance,
           abs(target.minY - windowFrame.minY) < tolerance,
           abs(target.width - windowFrame.width) < tolerance,
           abs(target.height - windowFrame.height) < tolerance {
            return nil
        }
        return target
    }

    private static func maxOptional(_ a: CGFloat?, _ b: CGFloat?) -> CGFloat? {
        switch (a, b) {
        case (let a?, let b?): return max(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }

    private static func minOptional(_ a: CGFloat?, _ b: CGFloat?) -> CGFloat? {
        switch (a, b) {
        case (let a?, let b?): return min(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }

    private static func fitAxis(
        origin: CGFloat,
        length: CGFloat,
        lower: CGFloat?,
        upper: CGFloat?,
        minimum: CGFloat
    ) -> (origin: CGFloat, length: CGFloat) {
        var o = origin
        var l = length
        let tol = tolerance

        if let lo = lower, o < lo - tol {
            if o + l - lo >= minimum {
                // Resize / zoom crossing the band: keep the far edge, shrink from the band side.
                l = o + l - lo
                o = lo
            } else {
                // Too short to shrink: lift the whole window out of the band.
                o = lo
            }
        }
        if let hi = upper, o + l > hi + tol {
            if hi - o >= minimum {
                l = hi - o
            } else {
                o = hi - l
            }
        }
        // Opposing bands: fit into the remaining interval. When the interval is narrower than the
        // minimum size, pin to the lower/left boundary so repeated evaluations cannot oscillate.
        if let lo = lower, let hi = upper {
            if hi > lo {
                let available = hi - lo
                if l > available + tol {
                    l = max(available, minimum)
                }
                if o < lo - tol { o = lo }
                if o + l > hi + tol {
                    if l <= available + tol {
                        o = hi - l
                    } else {
                        o = lo
                    }
                }
            } else {
                o = lo
            }
        }
        return (o, l)
    }
}

// MARK: - Engine

public struct WindowAvoidanceWindowState: Equatable, Sendable {
    public var key: Int64
    public var pid: Int32
    public var bundleID: String
    /// Current window frame in AppKit global coordinates.
    public var frame: CGRect
    /// Standard, non-minimized, non-own window that may be adjusted.
    public var isEligible: Bool
    /// True while a live drag session matches this window (see `WindowDragSession`).
    public var isUserDragging: Bool

    public init(
        key: Int64,
        pid: Int32,
        bundleID: String,
        frame: CGRect,
        isEligible: Bool,
        isUserDragging: Bool = false
    ) {
        self.key = key
        self.pid = pid
        self.bundleID = bundleID
        self.frame = frame
        self.isEligible = isEligible
        self.isUserDragging = isUserDragging
    }
}

public struct WindowAvoidanceAdjustment: Equatable, Sendable {
    public var key: Int64
    public var pid: Int32
    public var bundleID: String
    public var displayUUID: String
    /// Frame observed before the adjustment (AppKit global).
    public var oldFrame: CGRect
    /// Target frame the AX layer should apply (AppKit global).
    public var newFrame: CGRect
    public var reason: String

    public init(
        key: Int64,
        pid: Int32,
        bundleID: String,
        displayUUID: String,
        oldFrame: CGRect,
        newFrame: CGRect,
        reason: String
    ) {
        self.key = key
        self.pid = pid
        self.bundleID = bundleID
        self.displayUUID = displayUUID
        self.oldFrame = oldFrame
        self.newFrame = newFrame
        self.reason = reason
    }
}

/// A live mouse-drag session tracked by the App layer from global left-drag events. It stays
/// valid for a short grace period after the last drag event so late AX callbacks and the periodic
/// scan still classify the frame as part of the same drag instead of racing the release.
/// A session matches a specific window only when the app is the one the drag happened in with the
/// pointer inside that window's frame.
public struct WindowDragSession: Equatable, Sendable {
    public static let activeDuration: TimeInterval = 0.8
    public static let pointerTolerance: CGFloat = 2

    public var pid: Int32?
    public var pointerCG: CGPoint
    /// Uptime of the last observed left-mouse-drag event (0 when no drag has ever been seen).
    public var lastDragTime: TimeInterval
    /// The tracked window this drag belongs to, locked when the first matching move is seen so
    /// overlapping sibling windows of the same app cannot both be treated as dragged.
    public var lockedKey: Int64?

    public init(
        pid: Int32?,
        pointerCG: CGPoint,
        lastDragTime: TimeInterval,
        lockedKey: Int64? = nil
    ) {
        self.pid = pid
        self.pointerCG = pointerCG
        self.lastDragTime = lastDragTime
        self.lockedKey = lockedKey
    }

    public func isDragging(windowKey: Int64, windowPid: Int32, windowFrameCG: CGRect, now: TimeInterval) -> Bool {
        guard pid == windowPid, now - lastDragTime <= Self.activeDuration else { return false }
        if let lockedKey { return lockedKey == windowKey }
        return windowFrameCG.insetBy(dx: -Self.pointerTolerance, dy: -Self.pointerTolerance).contains(pointerCG)
    }
}

/// Stateful batch evaluator around `WindowAvoidancePlanner`.
/// The AX layer feeds observed window frames in and executes returned adjustments; after writing
/// it reports the read-back frame via `confirm` so refused corrections (app minimum sizes, stale
/// elements) are retried a bounded number of times and then left alone instead of fighting the app.
/// A pure move (same size, only origin changed) that the user is actually dragging (`userDragging`)
/// from a compliant frame into a band is remembered as deliberately placed and left alone —
/// including on later scans — until its size changes again (a resize or zoom) or it returns to a
/// compliant spot, which clears the exemption.
public final class WindowAvoidanceEngine {
    public static let maxAttempts = 3
    private static let confirmTolerance: CGFloat = 1.5

    public let limits: WindowAvoidanceLimits
    private var displays: [WindowAvoidanceDisplay] = []
    private var lastFrames: [Int64: CGRect] = [:]
    private var pending: [Int64: (observed: CGRect, target: CGRect)] = [:]
    private var rejected: [Int64: (observed: CGRect, target: CGRect)] = [:]
    /// Windows the user dragged (a pure move) from a compliant frame into a band. Their placement
    /// wins: while their size stays the same they are not pushed back, including on later scans.
    private var userPlaced: Set<Int64> = []

    public init(limits: WindowAvoidanceLimits = WindowAvoidanceLimits()) {
        self.limits = limits
    }

    public func updateDisplays(_ displays: [WindowAvoidanceDisplay]) {
        self.displays = displays
        // Reservation changes invalidate previous refusal bookkeeping so windows are retried.
        pending.removeAll()
        rejected.removeAll()
    }

    public func evaluate(_ windows: [WindowAvoidanceWindowState], reason: String) -> [WindowAvoidanceAdjustment] {
        var adjustments: [WindowAvoidanceAdjustment] = []
        for window in windows {
            guard window.isEligible, window.frame.width > 0, window.frame.height > 0 else {
                forget(window.key)
                continue
            }
            guard let display = dominantDisplay(for: window.frame), !display.bands.isEmpty else {
                // No reservation applies: remember the compliant frame as the gesture baseline.
                lastFrames[window.key] = window.frame
                pending[window.key] = nil
                rejected[window.key] = nil
                userPlaced.remove(window.key)
                continue
            }

            // While an AX write is in flight, ignore notifications from intermediate frames
            // (for example a window that resized but has not applied its new origin yet).
            if pending[window.key] != nil { continue }

            let target = WindowAvoidancePlanner.adjustedFrame(
                windowFrame: window.frame,
                bands: display.bands,
                displayBounds: display.frame,
                limits: limits
            )

            if let previous = lastFrames[window.key] {
                let sameSize = abs(previous.width - window.frame.width) < 0.75
                    && abs(previous.height - window.frame.height) < 0.75
                let moved = abs(previous.minX - window.frame.minX) >= WindowAvoidancePlanner.tolerance
                    || abs(previous.minY - window.frame.minY) >= WindowAvoidancePlanner.tolerance
                if sameSize, target != nil, userPlaced.contains(window.key) {
                    // A parked window: periodic rescans and further dragging inside the band
                    // keep its spot without re-emitting corrections.
                    lastFrames[window.key] = window.frame
                    continue
                }
                if sameSize, moved, target != nil, window.isUserDragging {
                    // A pure move while the user is actually dragging (mouse button held) that
                    // carries the window from a compliant frame into a band is a deliberate
                    // placement: remember it and leave it in place instead of pushing it out.
                    let previousCompliant = WindowAvoidancePlanner.adjustedFrame(
                        windowFrame: previous,
                        bands: display.bands,
                        displayBounds: display.frame,
                        limits: limits
                    ) == nil
                    if previousCompliant {
                        userPlaced.insert(window.key)
                        lastFrames[window.key] = window.frame
                        pending[window.key] = nil
                        rejected[window.key] = nil
                        continue
                    }
                }
                if target == nil || !sameSize {
                    // Back at a compliant spot (dragged out, or the band shrank), or a size
                    // change: the placement exemption ends so later band changes apply again.
                    userPlaced.remove(window.key)
                }
            }

            guard let target else {
                lastFrames[window.key] = window.frame
                rejected[window.key] = nil
                continue
            }

            if let refused = rejected[window.key],
               approxEqual(window.frame, refused.observed),
               approxEqual(target, refused.target) {
                // The app refused this exact correction; do not fight it until something changes.
                continue
            }

            pending[window.key] = (window.frame, target)
            adjustments.append(WindowAvoidanceAdjustment(
                key: window.key,
                pid: window.pid,
                bundleID: window.bundleID,
                displayUUID: display.displayUUID,
                oldFrame: window.frame,
                newFrame: target,
                reason: reason
            ))
        }
        return adjustments
    }

    /// Reports the frame read back after the AX write for `key` has settled.
    public func confirm(key: Int64, actualFrame: CGRect) {
        guard let inFlight = pending[key] else { return }
        pending[key] = nil
        lastFrames[key] = actualFrame

        if approxEqual(actualFrame, inFlight.target, tolerance: Self.confirmTolerance) {
            rejected[key] = nil
            return
        }
        // Any non-target result is treated as a refusal or a partial application. Re-planning
        // from an intermediate frame would compound the correction (for example shrinking a
        // side Dock's window width a second time), so keep backing off until the window changes
        // to a genuinely new frame.
        rejected[key] = (observed: actualFrame, target: inFlight.target)
    }

    public func forget(_ key: Int64) {
        lastFrames[key] = nil
        pending[key] = nil
        rejected[key] = nil
        userPlaced.remove(key)
    }

    /// Drops state for windows that no longer exist.
    public func retain(keys: Set<Int64>) {
        for key in lastFrames.keys where !keys.contains(key) { lastFrames[key] = nil }
        for key in pending.keys where !keys.contains(key) { pending[key] = nil }
        for key in rejected.keys where !keys.contains(key) { rejected[key] = nil }
        userPlaced.formIntersection(keys)
    }

    public func reset() {
        lastFrames.removeAll()
        pending.removeAll()
        rejected.removeAll()
        userPlaced.removeAll()
    }

    public func hasPending(_ key: Int64) -> Bool {
        pending[key] != nil
    }

    /// True only while `key` is still awaiting confirmation of `target`. A delayed callback
    /// from a superseded correction must not confirm or retry the replacement in flight.
    public func isPending(key: Int64, target: CGRect) -> Bool {
        pending[key]?.target == target
    }

    public func isRejected(_ key: Int64) -> Bool {
        rejected[key] != nil
    }

    private func dominantDisplay(for frame: CGRect) -> WindowAvoidanceDisplay? {
        var bestIndex: Int?
        var bestArea: CGFloat = 0
        for (index, display) in displays.enumerated() {
            let intersection = display.frame.intersection(frame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        if let bestIndex { return displays[bestIndex] }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return displays.first { $0.frame.contains(center) }
    }

    private func approxEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = WindowAvoidancePlanner.tolerance) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }
}
