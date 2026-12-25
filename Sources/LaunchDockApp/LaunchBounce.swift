import SwiftUI
import Combine
import AppKit
import LaunchDockCore

/// Reference-type state for one bouncing tile (CLT lacks the SwiftUIMacros plugin, so the app
/// target uses `@StateObject` instead of `@State`).
final class LaunchBounceState: ObservableObject {
    @Published var hopped = false
}

/// Shared launch-bounce state for the whole app. Publishes only when an app's bounce starts or
/// ends (a few times per launch), so every app tile can observe it without paying for unrelated
/// `AppModel` updates (config, running apps, badges...).
///
/// Tiles subscribe to `$bouncingBundleIDs` directly from their bounce modifier instead of
/// relying on parent views re-evaluating the leaf tile body: SwiftUI skips such updates for
/// unchanged leaf inputs (notably inside the magnification overlay's hosted cells), which
/// would otherwise leave a tile bouncing forever when the overlay cell is rebuilt mid-launch.
final class LaunchBounceCenter: ObservableObject {
    @Published private(set) var bouncingBundleIDs: Set<String> = []

    private let logger: AppLogger
    private var tracker = LaunchBounceTracker()
    private var pollWork: DispatchWorkItem?

    init(logger: AppLogger) {
        self.logger = logger
    }

    deinit {
        pollWork?.cancel()
    }

    func isBouncing(_ bundleID: String) -> Bool {
        bouncingBundleIDs.contains(bundleID)
    }

    /// Starts tracking `bundleID`; ignores duplicate starts while its bounce is already running.
    func begin(_ bundleID: String) {
        guard tracker.begin(bundleID, now: now) else { return }
        bouncingBundleIDs.insert(bundleID)
        logger.log("app_launch_bounce_started", ["role": "launcher", "bundle_id": bundleID])
        schedulePoll()
    }

    /// Ends the bounce immediately (for example when LaunchServices reports an open failure).
    func cancel(_ bundleID: String, reason: String) {
        guard tracker.cancel(bundleID) else { return }
        bouncingBundleIDs.remove(bundleID)
        logger.log("app_launch_bounce_ended", ["role": "launcher", "bundle_id": bundleID, "reason": reason])
        if tracker.entries.isEmpty {
            pollWork?.cancel()
            pollWork = nil
        }
    }

    func stopAll() {
        pollWork?.cancel()
        pollWork = nil
        tracker = LaunchBounceTracker()
        if !bouncingBundleIDs.isEmpty {
            bouncingBundleIDs.removeAll()
        }
    }

    private var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func schedulePoll() {
        guard pollWork == nil, !tracker.entries.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pollWork = nil
            self?.poll()
        }
        pollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchBouncePolicy.pollInterval, execute: work)
    }

    private func poll() {
        let now = self.now
        let running = NSWorkspace.shared.runningApplications
        for entry in Array(tracker.entries.values) where entry.finishedLaunchingAt == nil {
            if let application = running.first(where: { $0.bundleIdentifier == entry.bundleID }),
               application.isFinishedLaunching {
                tracker.markFinishedLaunching(entry.bundleID, now: now)
            }
        }
        for bundleID in Array(tracker.entries.keys) {
            guard let entry = tracker.entries[bundleID], now >= tracker.endTime(for: entry) else {
                continue
            }
            let reason = entry.finishedLaunchingAt == nil ? "timeout" : "launched"
            tracker.cancel(bundleID)
            bouncingBundleIDs.remove(bundleID)
            logger.log("app_launch_bounce_ended", ["role": "launcher", "bundle_id": bundleID, "reason": reason])
        }
        if !tracker.entries.isEmpty {
            schedulePoll()
        }
    }
}

/// Native-Dock-style launch bounce for one app tile. While `center` lists `bundleID`, the tile
/// hops away from `edge` repeatedly (two hops per cycle, like the system Dock), then settles
/// back when the launch ends.
struct LaunchBounceModifier: ViewModifier {
    let center: LaunchBounceCenter
    let bundleID: String
    let edge: Edge?
    let iconSize: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var state = LaunchBounceState()

    func body(content: Content) -> some View {
        let amplitude = LaunchBouncePolicy.amplitude(iconSize: iconSize)
        let offset: CGSize = {
            guard state.hopped, let edge else { return .zero }
            return edge.launchBounceOffset(amplitude: amplitude)
        }()
        return content
            .offset(offset)
            .onAppear {
                // A hosted overlay cell can be rebuilt while its app is already launching.
                apply(center.isBouncing(bundleID))
            }
            .onReceive(center.$bouncingBundleIDs) { ids in
                apply(ids.contains(bundleID))
            }
    }

    private func apply(_ bouncing: Bool) {
        if bouncing {
            guard !reduceMotion, !state.hopped else { return }
            startBounce()
        } else {
            stopBounce()
        }
    }

    private func startBounce() {
        guard let edge else { return }
        let amplitude = LaunchBouncePolicy.amplitude(iconSize: iconSize)
        guard amplitude > 0, edge.launchBounceOffset(amplitude: amplitude) != .zero else { return }
        withAnimation(
            .easeInOut(duration: LaunchBouncePolicy.hopDuration).repeatForever(autoreverses: true)
        ) {
            state.hopped = true
        }
    }

    private func stopBounce() {
        guard state.hopped else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
            state.hopped = false
        }
    }
}

extension View {
    /// Hops the view away from `edge` while `bundleID` is in `center.bouncingBundleIDs`.
    func launchBounce(center: LaunchBounceCenter, bundleID: String, edge: Edge?, iconSize: CGFloat) -> some View {
        modifier(LaunchBounceModifier(center: center, bundleID: bundleID, edge: edge, iconSize: iconSize))
    }
}
