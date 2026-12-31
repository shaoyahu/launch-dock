import Foundation
import AppKit
import ApplicationServices

public enum AccessibilityPermission {
    public static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// System Settings deep links for Privacy & Security → Accessibility.
    /// macOS 26+ uses the ExtensionKit Privacy & Security pane identifier; the legacy Security
    /// pane identifier remains as a fallback for older systems or when the new link is rejected.
    public static let settingsURLStrings: [String] = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    ]

    /// Opens Privacy & Security → Accessibility in System Settings. The system prompt alone
    /// is only shown once per app identity and may be missed, so the settings window is opened
    /// explicitly as well. Returns true once a deep link is accepted by the system.
    @discardableResult
    public static func openSettings(opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        for string in settingsURLStrings {
            guard let url = URL(string: string) else { continue }
            if opener(url) { return true }
        }
        return false
    }
}

public enum DockClickIntent: Equatable, Sendable {
    case launch
    case activate
    case activateAndRestore
    /// Running with no windows (closed to the background): send a LaunchServices reopen event.
    case reopen
    case minimize
    case noop
}

/// Minimizable window state reported by Accessibility for a running application.
/// `.unknown` means AX could not report a usable state; it must never be treated as
/// "all windows minimized" (that would make an active app impossible to minimize).
public enum DockWindowState: Equatable, Sendable {
    case unknown
    case noWindows
    case visibleWindows
    case allMinimized
}

/// Conservative classifier for the window state used by the dock click resolver. A missing
/// window list (AX read failure) is `.unknown`, never `.noWindows`; unreadable window states are
/// never folded into `.allMinimized` because they may still be visible.
public enum DockWindowStateClassifier {
    /// - Parameters:
    ///   - windowCount: number of AX windows, or nil when the window list could not be read.
    ///   - visible: windows whose minimized state read as false.
    ///   - minimized: windows whose minimized state read as true.
    ///   - unreadable: windows present in the list whose minimized state could not be read.
    public static func classify(
        windowCount: Int?,
        visible: Int,
        minimized: Int,
        unreadable: Int
    ) -> DockWindowState {
        guard let windowCount else { return .unknown }
        if windowCount <= 0 { return .noWindows }
        if visible > 0 { return .visibleWindows }
        if unreadable > 0 { return .unknown }
        return minimized > 0 ? .allMinimized : .unknown
    }
}

public enum DockClickResolver {
    /// System-Dock-style click behavior:
    /// - not running → launch
    /// - running with no windows (closed to the background) → reopen through LaunchServices;
    ///   plain activation shows nothing because the app never creates a window on activate
    /// - running, frontmost, with a visible window → minimize its windows
    /// - running, frontmost, all windows minimized → restore them so a second click reopens
    /// - running, not frontmost → activate and restore minimized windows when Accessibility is available
    ///
    /// Without Accessibility the window list is unavailable: an active app click degrades to a
    /// no-op and an inactive app click only activates it.
    public static func intent(
        isRunning: Bool,
        isActive: Bool,
        axTrusted: Bool,
        windowState: DockWindowState = .unknown
    ) -> DockClickIntent {
        if !isRunning { return .launch }
        guard axTrusted else { return isActive ? .noop : .activate }
        switch windowState {
        case .noWindows:
            return .reopen
        case .allMinimized:
            // Minimizing leaves the app frontmost with every window minimized; the next
            // click must bring those windows back instead of trying to minimize nothing.
            return .activateAndRestore
        case .visibleWindows, .unknown:
            return isActive ? .minimize : .activateAndRestore
        }
    }
}

/// Accessibility-backed features (minimize/restore windows, experimental badge mirroring).
/// Every entry point checks trust first and degrades to no-op / empty results.
public final class AccessibilityService {
    /// Not declared in the public SDK headers; looked up as a raw attribute name.
    /// Kept behind the experimental badge toggle (default off).
    public static let statusLabelAttribute = "AXStatusLabel" as CFString

    public init() {}

    public var isTrusted: Bool {
        AccessibilityPermission.isTrusted()
    }

    @discardableResult
    public func requestPrompt() -> Bool {
        AccessibilityPermission.requestPrompt()
    }

    /// Minimizes all currently non-minimized windows of the app. Returns number of windows changed.
    @discardableResult
    public func minimizeAllWindows(pid: pid_t) -> Int {
        guard isTrusted else { return 0 }
        var changed = 0
        for window in windows(of: pid) {
            guard let minimized = minimizedState(of: window), !minimized else { continue }
            if setMinimized(window, true) { changed += 1 }
        }
        return changed
    }

    /// Classifies the app's current windows using the same readable `kAXMinimizedAttribute`
    /// values `minimizeAllWindows` / `restoreMinimizedWindows` act on. Windows whose minimized
    /// state cannot be read are ignored; if the app has windows but none are readable the state
    /// is `.unknown` rather than `.allMinimized`.
    public func windowState(pid: pid_t) -> DockWindowState {
        guard isTrusted else { return .unknown }
        let windows = readableWindows(of: pid)
        var visible = 0
        var minimized = 0
        var unreadable = 0
        for window in windows ?? [] {
            guard let isMinimized = minimizedState(of: window) else {
                unreadable += 1
                continue
            }
            if isMinimized {
                minimized += 1
            } else {
                visible += 1
            }
        }
        return DockWindowStateClassifier.classify(
            windowCount: windows?.count,
            visible: visible,
            minimized: minimized,
            unreadable: unreadable
        )
    }

    /// Restores all minimized windows of the app. Returns number of windows changed.
    @discardableResult
    public func restoreMinimizedWindows(pid: pid_t) -> Int {
        guard isTrusted else { return 0 }
        var changed = 0
        for window in windows(of: pid) {
            guard let minimized = minimizedState(of: window), minimized else { continue }
            if setMinimized(window, false) { changed += 1 }
        }
        return changed
    }

    /// Mirrors badge labels from the system Dock's accessibility tree.
    /// Keyed by the Dock item title (usually the app's localized name).
    public func readDockBadges() -> [String: String] {
        guard isTrusted else { return [:] }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }
        let appElement = AXUIElementCreateApplication(dock.processIdentifier)
        var result: [String: String] = [:]
        var visited = 0
        let limit = 800

        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 7, visited < limit else { return }
            visited += 1
            if stringAttribute(element, kAXSubroleAttribute as CFString) == "AXApplicationDockItem" {
                if let title = stringAttribute(element, kAXTitleAttribute as CFString),
                   !title.isEmpty,
                   let badge = stringAttribute(element, Self.statusLabelAttribute),
                   !badge.isEmpty {
                    result[title] = badge
                }
            }
            if let children = childElements(of: element) {
                for child in children {
                    visit(child, depth: depth + 1)
                }
            }
        }

        if let children = childElements(of: appElement) {
            for child in children {
                visit(child, depth: 0)
            }
        }
        return result
    }

    // MARK: AX helpers

    private func windows(of pid: pid_t) -> [AXUIElement] {
        readableWindows(of: pid) ?? []
    }

    /// Returns nil when AX could not read the window list (distinct from a successful empty
    /// list, which means the app really has no windows).
    private func readableWindows(of pid: pid_t) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? [AXUIElement]) ?? []
    }

    private func minimizedState(of window: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }

    @discardableResult
    private func setMinimized(_ window: AXUIElement, _ minimized: Bool) -> Bool {
        let value: CFTypeRef = minimized ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value) == .success
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private func childElements(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? [AXUIElement]
    }
}
