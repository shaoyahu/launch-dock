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
/// - A **pure move** (same size, only origin changed) is pushed back as a whole, keeping its size.
/// - If shrinking would go below the minimum size, the window is pushed out of the band instead.
/// - Opposing bands (top + bottom, left + right) are solved against the remaining interval; when
///   the app's minimum size does not fit, the lower/left band wins so results stay deterministic.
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
        previousFrame: CGRect?,
        bands: [ReservedBand],
        limits: WindowAvoidanceLimits = WindowAvoidanceLimits()
    ) -> CGRect? {
        guard !bands.isEmpty, windowFrame.width > 0, windowFrame.height > 0 else { return nil }

        let bottom = bands.filter { $0.edge == .bottom }.map(\.boundary).max()
        let top = bands.filter { $0.edge == .top }.map(\.boundary).min()
        let left = bands.filter { $0.edge == .left }.map(\.boundary).max()
        let right = bands.filter { $0.edge == .right }.map(\.boundary).min()

        let pureMove: Bool = {
            guard let previous = previousFrame else { return false }
            let sameSize = abs(previous.width - windowFrame.width) < 0.75
                && abs(previous.height - windowFrame.height) < 0.75
            let moved = abs(previous.minX - windowFrame.minX) >= tolerance
                || abs(previous.minY - windowFrame.minY) >= tolerance
            return sameSize && moved
        }()

        let vertical = fitAxis(
            origin: windowFrame.minY,
            length: windowFrame.height,
            lower: bottom,
            upper: top,
            minimum: limits.minHeight,
            pureMove: pureMove
        )
        let horizontal = fitAxis(
            origin: windowFrame.minX,
            length: windowFrame.width,
            lower: left,
            upper: right,
            minimum: limits.minWidth,
            pureMove: pureMove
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

    private static func fitAxis(
        origin: CGFloat,
        length: CGFloat,
        lower: CGFloat?,
        upper: CGFloat?,
        minimum: CGFloat,
        pureMove: Bool
    ) -> (origin: CGFloat, length: CGFloat) {
        var o = origin
        var l = length
        let tol = tolerance

        if let lo = lower, o < lo - tol {
            if pureMove {
                o = lo
            } else if o + l - lo >= minimum {
                // Resize / zoom crossing the band: keep the far edge, shrink from the band side.
                l = o + l - lo
                o = lo
            } else {
                // Too short to shrink: lift the whole window out of the band.
                o = lo
            }
        }
        if let hi = upper, o + l > hi + tol {
            if pureMove {
                o = hi - l
            } else if hi - o >= minimum {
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

    public init(key: Int64, pid: Int32, bundleID: String, frame: CGRect, isEligible: Bool) {
        self.key = key
        self.pid = pid
        self.bundleID = bundleID
        self.frame = frame
        self.isEligible = isEligible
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

/// Stateful batch evaluator around `WindowAvoidancePlanner`.
/// The AX layer feeds observed window frames in and executes returned adjustments; after writing
/// it reports the read-back frame via `confirm` so refused corrections (app minimum sizes, stale
/// elements) are retried a bounded number of times and then left alone instead of fighting the app.
public final class WindowAvoidanceEngine {
    public static let maxAttempts = 3
    private static let confirmTolerance: CGFloat = 1.5

    public let limits: WindowAvoidanceLimits
    private var displays: [WindowAvoidanceDisplay] = []
    private var lastFrames: [Int64: CGRect] = [:]
    private var pending: [Int64: (observed: CGRect, target: CGRect)] = [:]
    private var rejected: [Int64: (observed: CGRect, target: CGRect)] = [:]
    private var attemptCounts: [Int64: Int] = [:]

    public init(limits: WindowAvoidanceLimits = WindowAvoidanceLimits()) {
        self.limits = limits
    }

    public func updateDisplays(_ displays: [WindowAvoidanceDisplay]) {
        self.displays = displays
        // Reservation changes invalidate previous refusal bookkeeping so windows are retried.
        pending.removeAll()
        rejected.removeAll()
        attemptCounts.removeAll()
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
                attemptCounts[window.key] = nil
                continue
            }

            if let inFlight = pending[window.key], approxEqual(window.frame, inFlight.observed) {
                // Wait for the in-flight write to be confirmed before emitting again.
                continue
            }
            pending[window.key] = nil

            let target = WindowAvoidancePlanner.adjustedFrame(
                windowFrame: window.frame,
                previousFrame: lastFrames[window.key],
                bands: display.bands,
                limits: limits
            )

            guard let target else {
                lastFrames[window.key] = window.frame
                rejected[window.key] = nil
                attemptCounts[window.key] = nil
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

    /// Reports the frame read back after the AX write for `key`.
    public func confirm(key: Int64, actualFrame: CGRect) {
        guard let inFlight = pending[key] else { return }
        pending[key] = nil
        lastFrames[key] = actualFrame

        if approxEqual(actualFrame, inFlight.target, tolerance: Self.confirmTolerance) {
            rejected[key] = nil
            attemptCounts[key] = nil
            return
        }
        let attempts = (attemptCounts[key] ?? 0) + 1
        attemptCounts[key] = attempts
        if attempts >= Self.maxAttempts || approxEqual(actualFrame, inFlight.observed, tolerance: 1.0) {
            rejected[key] = (observed: actualFrame, target: inFlight.target)
        }
    }

    public func forget(_ key: Int64) {
        lastFrames[key] = nil
        pending[key] = nil
        rejected[key] = nil
        attemptCounts[key] = nil
    }

    /// Drops state for windows that no longer exist.
    public func retain(keys: Set<Int64>) {
        for key in lastFrames.keys where !keys.contains(key) { lastFrames[key] = nil }
        for key in pending.keys where !keys.contains(key) { pending[key] = nil }
        for key in rejected.keys where !keys.contains(key) { rejected[key] = nil }
        for key in attemptCounts.keys where !keys.contains(key) { attemptCounts[key] = nil }
    }

    public func reset() {
        lastFrames.removeAll()
        pending.removeAll()
        rejected.removeAll()
        attemptCounts.removeAll()
    }

    public func hasPending(_ key: Int64) -> Bool {
        pending[key] != nil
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
