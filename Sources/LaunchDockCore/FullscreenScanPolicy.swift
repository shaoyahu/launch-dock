import Foundation

public enum FullscreenScanReason: Equatable, Sendable {
    case periodic
    case spaceChange
    /// Grace-period rescan that applies a full-screen exit even if no Space notification arrives.
    case forced
}

/// Decides which full-screen displays to keep after a scan.
///
/// While a full-screen Space is closing, a periodic scan can transiently see no full-screen
/// window (the green-button subrole flips before the Space switch completes). Showing the strip
/// on that result would put it on the still-active full-screen Space, so periodic scans never
/// drop a display from the full-screen set; the Space-change scan (after the switch settles) or
/// the grace-period `.forced` rescan applies the exit.
public enum FullscreenScanPolicy {
    public struct Result: Equatable, Sendable {
        public var applied: Set<String>
        public var heldRemoval: Bool

        public init(applied: Set<String>, heldRemoval: Bool) {
            self.applied = applied
            self.heldRemoval = heldRemoval
        }
    }

    public static func resolve(
        current: Set<String>,
        scanned: Set<String>,
        reason: FullscreenScanReason
    ) -> Result {
        guard reason == .periodic else {
            return Result(applied: scanned, heldRemoval: false)
        }
        let removed = current.subtracting(scanned)
        return Result(applied: scanned.union(removed), heldRemoval: !removed.isEmpty)
    }
}
