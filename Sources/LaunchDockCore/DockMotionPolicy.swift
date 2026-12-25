import Foundation

/// Reveal/hide cadence for one dock.
///
/// Full-screen Spaces use the native Dock's quick rhythm: the strip starts moving the instant
/// the pointer reaches the edge and retracts shortly after it leaves. Desktop auto-hide keeps
/// the slower, deliberately composed cadence configured on the dock.
public enum DockMotionPolicy {
    public static let fullscreenRevealDelay: Double = 0
    public static let fullscreenHideDelay: Double = 0.12

    public static func revealDelay(fullscreen: Bool, configured: Double) -> Double {
        guard !fullscreen else { return fullscreenRevealDelay }
        return max(0, configured)
    }

    public static func hideDelay(fullscreen: Bool, configured: Double) -> Double {
        guard !fullscreen else { return fullscreenHideDelay }
        return max(0, configured)
    }
}

extension DockStateMachine {
    /// Handles an event using the dock's configured desktop delays, substituting the quick
    /// full-screen cadence while this dock follows full-screen Space semantics.
    public mutating func handle(
        _ event: DockEvent,
        configuredRevealDelay: Double,
        configuredHideDelay: Double
    ) -> [DockEffect] {
        handle(
            event,
            revealDelay: DockMotionPolicy.revealDelay(fullscreen: isFullscreen, configured: configuredRevealDelay),
            hideDelay: DockMotionPolicy.hideDelay(fullscreen: isFullscreen, configured: configuredHideDelay)
        )
    }
}
