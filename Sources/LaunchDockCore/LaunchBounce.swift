import Foundation
import CoreGraphics

/// Timing, geometry and pure policy for the Dock-style bounce shown while an app opened from
/// LaunchDock is still launching (not running before the click).
public enum LaunchBouncePolicy {
    /// Bounce at least this long so a fast launch still shows two full hops like the native Dock.
    public static let minimumDuration: TimeInterval = 0.9
    /// Hard cap when the process never reports finished launching (hung or failed launches).
    public static let maximumDuration: TimeInterval = 3.0
    /// One-way hop duration; a full bounce is a hop out and back.
    public static let hopDuration: TimeInterval = 0.22
    /// Poll cadence while waiting for `NSRunningApplication.isFinishedLaunching`.
    public static let pollInterval: TimeInterval = 0.1
    /// Upper bound for the hop offset. The strip always reserves at least 14pt between tile
    /// artwork and the pill edge (`DockStripCalculator.padding` + `thicknessExtra / 2`), so a
    /// 12pt hop stays inside the clipped strip surface and the magnification overlay cell.
    public static let maximumAmplitude: CGFloat = 12
    /// Smallest hop offset for tiny icons (e.g. the 22pt shelf glyph).
    public static let minimumAmplitude: CGFloat = 6
    /// Peak offset from rest: a quarter of the icon size, clamped to the strip's inner margin.
    public static func amplitude(iconSize: CGFloat) -> CGFloat {
        min(maximumAmplitude, max(minimumAmplitude, iconSize * 0.25))
    }

    /// Only launching a non-running app should bounce. Already-running apps are activated,
    /// reopened-only system apps (Finder) never leave the running state, and Reduce Motion
    /// skips the hop entirely.
    public static func shouldBounce(isRunning: Bool, requiresReopen: Bool, reduceMotion: Bool) -> Bool {
        !isRunning && !requiresReopen && !reduceMotion
    }
}

/// Pure bookkeeping for in-flight launch bounces, driven by a monotonic clock
/// (`ProcessInfo.processInfo.systemUptime` in the app). Kept separate from AppKit so the
/// minimum-hop, finished-launching and timeout rules can be unit tested.
public struct LaunchBounceTracker: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let bundleID: String
        public let startedAt: TimeInterval
        public var finishedLaunchingAt: TimeInterval?
    }

    public private(set) var entries: [String: Entry] = [:]
    public let minimumDuration: TimeInterval
    public let maximumDuration: TimeInterval

    public init(
        minimumDuration: TimeInterval = LaunchBouncePolicy.minimumDuration,
        maximumDuration: TimeInterval = LaunchBouncePolicy.maximumDuration
    ) {
        self.minimumDuration = minimumDuration
        self.maximumDuration = maximumDuration
    }

    /// Starts tracking `bundleID`. Returns `false` when a bounce is already running for it, so a
    /// repeated click during launch never restarts the animation.
    @discardableResult
    public mutating func begin(_ bundleID: String, now: TimeInterval) -> Bool {
        guard entries[bundleID] == nil else { return false }
        entries[bundleID] = Entry(bundleID: bundleID, startedAt: now)
        return true
    }

    /// Records that the process finished launching. Only the first finish time counts.
    @discardableResult
    public mutating func markFinishedLaunching(_ bundleID: String, now: TimeInterval) -> Bool {
        guard var entry = entries[bundleID], entry.finishedLaunchingAt == nil else { return false }
        entry.finishedLaunchingAt = now
        entries[bundleID] = entry
        return true
    }

    @discardableResult
    public mutating func cancel(_ bundleID: String) -> Bool {
        entries.removeValue(forKey: bundleID) != nil
    }

    /// When the bounce for `entry` should stop: at least `minimumDuration`, then as soon as the
    /// app reports finished launching, and never past `maximumDuration`.
    public func endTime(for entry: Entry) -> TimeInterval {
        let minimumEnd = entry.startedAt + minimumDuration
        let maximumEnd = entry.startedAt + maximumDuration
        guard let finishedAt = entry.finishedLaunchingAt else { return maximumEnd }
        return min(max(minimumEnd, finishedAt), maximumEnd)
    }

    public func isBouncing(_ bundleID: String, now: TimeInterval) -> Bool {
        guard let entry = entries[bundleID] else { return false }
        return now < endTime(for: entry)
    }

    /// Removes entries whose bounce window has ended and returns their bundle IDs.
    @discardableResult
    public mutating func prune(now: TimeInterval) -> [String] {
        let expired = entries
            .filter { now >= endTime(for: $0.value) }
            .map(\.key)
            .sorted()
        for bundleID in expired {
            entries.removeValue(forKey: bundleID)
        }
        return expired
    }
}

public extension Edge {
    /// Offset of the bounce peak, away from the screen edge (into the screen), matching how
    /// the native Dock hops its icon inward. SwiftUI coordinates grow downward on the y axis.
    func launchBounceOffset(amplitude: CGFloat) -> CGSize {
        switch self {
        case .left: return CGSize(width: amplitude, height: 0)
        case .right: return CGSize(width: -amplitude, height: 0)
        case .bottom: return CGSize(width: 0, height: -amplitude)
        case .top: return CGSize(width: 0, height: amplitude)
        }
    }
}
