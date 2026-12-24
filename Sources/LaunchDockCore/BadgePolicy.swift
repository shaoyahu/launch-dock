import Foundation

/// Rules for the experimental notification-badge switch.
///
/// `GlobalSettings.experimentalBadgesEnabled` is the master switch: turning it on must make
/// badges appear without a second trip through every dock's settings, so it also turns on
/// `DockBehavior.showBadges` for every existing dock. Docks can still opt out individually
/// afterwards, and turning the master switch off only clears the master flag (leaving the
/// per-dock choices untouched) so re-enabling it restores the "everything on" state.
public enum BadgePolicy {
    public static func applyMasterToggle(_ enabled: Bool, to document: inout ConfigDocument) {
        document.settings.experimentalBadgesEnabled = enabled
        guard enabled else { return }
        for uuid in document.displays.keys {
            guard var display = document.displays[uuid] else { continue }
            for index in display.docks.indices {
                display.docks[index].behavior.showBadges = true
            }
            document.displays[uuid] = display
        }
    }

    /// A newly added dock inherits the master switch so an enabled feature keeps working
    /// on docks created later without another visit to the dock card.
    public static func defaultShowBadges(masterEnabled: Bool) -> Bool {
        masterEnabled
    }
}
