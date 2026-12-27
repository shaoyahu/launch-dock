import Foundation
import ApplicationServices

/// Result of one Accessibility read of an application's main menu bar.
///
/// `menus` is the value snapshot rendered by the context menu. `elements` maps each node id to
/// the live `AXUIElement` that can be pressed, so invoking an item does not need to re-read the
/// whole tree; `AppMenuStore` falls back to a fresh read when a cached element has gone stale.
public struct AppMenuReadResult {
    public let menus: [AppMenuNode]
    public let elements: [String: AXUIElement]

    public init(menus: [AppMenuNode], elements: [String: AXUIElement]) {
        self.menus = menus
        self.elements = elements
    }
}

/// Reads an application's main menu bar (including background apps and without opening any
/// menu) through the public Accessibility API and presses menu items via `AXPress`.
///
/// Every entry point is read-only/write-through the target app's own menu bar; no private API
/// is used. Callers must hold Accessibility trust and treat a nil result as "unavailable".
public enum AppMenuReader {
    public static let defaultTimeout: Float = 0.6

    private static let appleMenuTitle = AppMenuBuilder.appleMenuTitle

    /// Reads the menu bar of the process `pid`. Returns nil when the application exposes no
    /// menu bar or Accessibility cannot read it.
    public static func read(pid: pid_t, timeout: Float = defaultTimeout) -> AppMenuReadResult? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        guard let barRef = attribute(application, kAXMenuBarAttribute as CFString),
              CFGetTypeID(barRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let bar = barRef as! AXUIElement
        var rawRoots: [AppMenuRawItem] = []
        var elements: [String: AXUIElement] = [:]

        for (index, top) in children(bar).enumerated() {
            guard string(top, kAXRoleAttribute as CFString) == "AXMenuBarItem" else { continue }
            let rawTitle = string(top, kAXTitleAttribute as CFString) ?? ""
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            // Skip the system-wide Apple menu before walking its (large, slow) subtree.
            if title == appleMenuTitle { continue }
            guard let menu = children(top).first(where: {
                string($0, kAXRoleAttribute as CFString) == "AXMenu"
            }) else { continue }
            let uid = "\(index)"
            let enabled = bool(top, kAXEnabledAttribute as CFString) ?? true
            let items = readMenuItems(menu, parentUID: uid, elements: &elements)
            rawRoots.append(
                AppMenuRawItem(
                    uid: uid,
                    role: .menuBarItem,
                    title: rawTitle,
                    isEnabled: enabled,
                    children: [
                        AppMenuRawItem(uid: "\(uid).menu", role: .menu, title: "", children: items)
                    ]
                )
            )
        }

        let menus = AppMenuBuilder.build(from: rawRoots)
        guard !menus.isEmpty else { return nil }
        return AppMenuReadResult(menus: menus, elements: elements)
    }

    /// Performs `AXPress` on one menu item element. Returns true when Accessibility accepted
    /// the action; the target app executes the command in its own context.
    public static func press(element: AXUIElement, timeout: Float = defaultTimeout) -> Bool {
        AXUIElementSetMessagingTimeout(element, timeout)
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    // MARK: Traversal

    private static func readMenuItems(
        _ menu: AXUIElement,
        parentUID: String,
        elements: inout [String: AXUIElement]
    ) -> [AppMenuRawItem] {
        let rawChildren = children(menu)
        var items: [AppMenuRawItem] = []
        for (index, child) in rawChildren.enumerated() {
            guard string(child, kAXRoleAttribute as CFString) == "AXMenuItem" else { continue }
            let uid = "\(parentUID).\(index)"
            let rawTitle = string(child, kAXTitleAttribute as CFString) ?? ""
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let modifiers = int(child, kAXMenuItemCmdModifiersAttribute as CFString)

            if title.isEmpty {
                // Empty titles are separators or hidden containers (for example Finder's tags
                // picker, which hosts a radio group instead of a submenu).
                if !children(child).isEmpty { continue }
                items.append(AppMenuRawItem(uid: uid, role: .menuItem, title: "", isEnabled: false))
                continue
            }
            // AppKit exposes Option-key alternate items even while the real menu hides them.
            if let modifiers, modifiers & 0x2 != 0 { continue }

            let enabled = bool(child, kAXEnabledAttribute as CFString) ?? true
            let submenu = children(child).first(where: {
                string($0, kAXRoleAttribute as CFString) == "AXMenu"
            })
            if let submenu {
                let rawSubitems = readMenuItems(submenu, parentUID: uid, elements: &elements)
                elements[uid] = child
                items.append(
                    AppMenuRawItem(
                        uid: uid,
                        role: .menuItem,
                        title: rawTitle,
                        isEnabled: enabled,
                        commandModifiers: modifiers,
                        children: [
                            AppMenuRawItem(uid: "\(uid).menu", role: .menu, title: "", children: rawSubitems)
                        ]
                    )
                )
            } else {
                items.append(
                    AppMenuRawItem(
                        uid: uid,
                        role: .menuItem,
                        title: rawTitle,
                        isEnabled: enabled,
                        commandChar: string(child, kAXMenuItemCmdCharAttribute as CFString) ?? "",
                        commandVirtualKey: int(child, kAXMenuItemCmdVirtualKeyAttribute as CFString),
                        commandModifiers: modifiers,
                        markChar: string(child, kAXMenuItemMarkCharAttribute as CFString) ?? ""
                    )
                )
                elements[uid] = child
            }
        }
        return items
    }

    // MARK: AX helpers

    private static func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: CFString) -> String? {
        attribute(element, name) as? String
    }

    private static func bool(_ element: AXUIElement, _ name: CFString) -> Bool? {
        (attribute(element, name) as? NSNumber)?.boolValue
    }

    private static func int(_ element: AXUIElement, _ name: CFString) -> Int? {
        (attribute(element, name) as? NSNumber)?.intValue
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement]) ?? []
    }
}
