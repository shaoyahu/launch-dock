import Foundation

/// A window currently minimized in another app, as read through Accessibility.
/// `Element` is the retained Accessibility window element used to restore it; keeping it
/// generic lets the identity tracker be unit-tested without live Accessibility objects.
public struct MinimizedWindowCandidate<Element> {
    public var element: Element
    public var pid: Int32
    public var bundleID: String
    public var appName: String
    public var title: String

    public init(element: Element, pid: Int32, bundleID: String, appName: String, title: String) {
        self.element = element
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
    }
}

/// One mirrored minimized window as shown in a dock strip.
public struct MinimizedWindowEntry: Equatable, Identifiable, Sendable {
    public let id: String
    public let pid: Int32
    public let bundleID: String
    public let appName: String
    /// Window title with newlines/tabs collapsed; may be empty for untitled windows.
    public let title: String

    public init(id: String, pid: Int32, bundleID: String, appName: String, title: String) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
    }

    /// Label under the app icon: the window title, falling back to the app name (or bundle ID).
    public var displayTitle: String {
        if !title.isEmpty { return title }
        if !appName.isEmpty { return appName }
        return bundleID
    }
}

/// Assigns stable display IDs to the currently minimized windows.
///
/// Identity follows the Accessibility window element, not the window title: closing or
/// reordering identically titled windows never relabels the survivors, so a click always
/// restores the window the user saw. New windows receive monotonically increasing IDs.
public struct MinimizedWindowTracker<Element> {
    public struct Tracked {
        public var id: String
        public var candidate: MinimizedWindowCandidate<Element>
    }

    public private(set) var tracked: [Tracked] = []
    private var nextNumber = 1

    public init() {}

    /// Reconciles the tracker with a fresh scan and returns display entries in scan order.
    /// `sameElement` identifies the same Accessibility window element across scans (e.g. `CFEqual`).
    public mutating func update(
        _ candidates: [MinimizedWindowCandidate<Element>],
        sameElement: (Element, Element) -> Bool
    ) -> [MinimizedWindowEntry] {
        var previous = tracked
        var next: [Tracked] = []
        next.reserveCapacity(candidates.count)
        var entries: [MinimizedWindowEntry] = []
        entries.reserveCapacity(candidates.count)

        for candidate in candidates {
            let id: String
            if let index = previous.firstIndex(where: { sameElement($0.candidate.element, candidate.element) }) {
                id = previous.remove(at: index).id
            } else {
                id = "minimized-\(nextNumber)"
                nextNumber += 1
            }
            let title = Self.normalizedTitle(candidate.title)
            next.append(Tracked(id: id, candidate: candidate))
            entries.append(MinimizedWindowEntry(
                id: id,
                pid: candidate.pid,
                bundleID: candidate.bundleID,
                appName: candidate.appName,
                title: title
            ))
        }
        tracked = next
        return entries
    }

    /// The retained window element for an entry ID, or nil when that window is no longer minimized.
    public func element(for id: String) -> Element? {
        tracked.first(where: { $0.id == id })?.candidate.element
    }

    /// The owning process ID for an entry ID, or nil when that window is no longer minimized.
    public func pid(for id: String) -> Int32? {
        tracked.first(where: { $0.id == id })?.candidate.pid
    }

    public mutating func removeAll() {
        tracked.removeAll()
    }

    /// Collapses newlines/tabs and trims surrounding whitespace so titles render on one line.
    public static func normalizedTitle(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isNewline || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
