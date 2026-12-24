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
    case minimize
    case noop
}

public enum DockClickResolver {
    /// System-Dock-style click behavior:
    /// - not running → launch
    /// - running, frontmost → minimize its windows (no-op without Accessibility)
    /// - running, not frontmost → activate and restore minimized windows when Accessibility is available
    public static func intent(isRunning: Bool, isActive: Bool, axTrusted: Bool) -> DockClickIntent {
        if !isRunning { return .launch }
        if isActive { return axTrusted ? .minimize : .noop }
        return axTrusted ? .activateAndRestore : .activate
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
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else {
            return []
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
