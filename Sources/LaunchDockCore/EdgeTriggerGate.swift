import Foundation

/// Guards the invisible edge trigger against the tracking-area `mouseEntered` that AppKit fires
/// when a panel is ordered in under a stationary pointer.
///
/// Entering full screen while the pointer still rests on the strip edge (common after clicking
/// a tile on a bottom dock) orders the trigger panel in beneath that same pointer. Treating the
/// resulting synthetic enter as a fresh edge gesture would immediately reveal the strip again
/// over the full-screen app. The gate suppresses entry until the pointer has actually left the
/// trigger once; a later deliberate edge hover then reveals normally.
public struct EdgeTriggerGate: Equatable, Sendable {
    public private(set) var isSuppressed = false

    public init() {}

    /// True only when a real pointer entry may reveal the strip.
    public var allowsEntry: Bool { !isSuppressed }

    /// Call right before ordering the trigger panel in. If the pointer is already inside the
    /// trigger rect, that presence is stale and must not reveal anything until it exits.
    public mutating func triggerShown(pointerInside: Bool) {
        isSuppressed = pointerInside
    }

    public mutating func pointerExited() {
        isSuppressed = false
    }

    public mutating func triggerHidden() {
        isSuppressed = false
    }
}
