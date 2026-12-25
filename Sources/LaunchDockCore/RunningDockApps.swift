import Foundation

/// Point-in-time description of a running application, independent of AppKit so the
/// transient-strip policy can be tested deterministically.
public struct RunningAppSnapshot: Equatable, Identifiable, Sendable {
    public var bundleID: String
    /// Fallback display name when the app is not in the library (library names win in the UI).
    public var name: String
    public var path: String
    public var launchDate: Date?
    /// True only for regular foreground apps (`NSApplicationActivationPolicy.regular`).
    public var isRegular: Bool

    public var id: String { bundleID }

    public init(
        bundleID: String,
        name: String,
        path: String = "",
        launchDate: Date? = nil,
        isRegular: Bool = true
    ) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.launchDate = launchDate
        self.isRegular = isRegular
    }
}

/// Pure policy for the collapsed strip's transient running-app section.
public enum RunningDockApps {
    /// Apps that appear transiently in one dock's collapsed strip.
    ///
    /// Every dock uses the same rule, so an unpinned running app appears in all docks at once.
    /// It disappears as soon as the app is no longer running or the user pins it in that dock.
    /// - Background / accessory apps (`LSUIElement`, agents) never appear, matching the system Dock.
    /// - Apps already pinned in the queried dock are excluded to avoid a duplicate tile.
    /// - Older running apps come first; newly launched apps are appended after them.
    public static func transientApps(
        running: [RunningAppSnapshot],
        pinned: [PinnedItem],
        excludedBundleIDs: Set<String> = []
    ) -> [RunningAppSnapshot] {
        let pinnedApps = Set(pinned.compactMap { item -> String? in
            guard case .app(let bundleID) = item else { return nil }
            return bundleID
        })
        let sorted = running
            .filter { $0.isRegular && !$0.bundleID.isEmpty }
            .filter { !pinnedApps.contains($0.bundleID) && !excludedBundleIDs.contains($0.bundleID) }
            .sorted { lhs, rhs in
                switch (lhs.launchDate, rhs.launchDate) {
                case let (left?, right?) where left != right:
                    return left < right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    break
                }
                let byName = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if byName != .orderedSame { return byName == .orderedAscending }
                return lhs.bundleID < rhs.bundleID
            }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.bundleID).inserted }
    }
}
