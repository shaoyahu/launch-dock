import Foundation

// MARK: - Shortcut

/// Keyboard shortcut shown next to a running app's menu item, normalized from the
/// Accessibility menu attributes (`AXMenuItemCmdChar`, `AXMenuItemCmdVirtualKey`,
/// `AXMenuItemCmdModifiers`).
///
/// Accessibility uses an AppKit-specific modifier bitmask where Command is implied unless
/// `noCommand` is set and Option marks Option-hidden alternate items. The display string
/// follows Apple's symbol order: Control, Option, Shift, Command, then the key.
public struct AppMenuShortcut: Equatable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let shift = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public enum SpecialKey: String, Equatable, Hashable, Sendable {
        case upArrow
        case downArrow
        case leftArrow
        case rightArrow
        case escape
        case `return`
        case tab
        case space
        case delete
        case forwardDelete
        case home
        case end
        case pageUp
        case pageDown
    }

    /// Normalized printable key (lowercased for letters); empty when `specialKey` is set.
    public let key: String
    public let specialKey: SpecialKey?
    public let modifiers: Modifiers

    private static let specialKeysByVirtualKey: [Int: SpecialKey] = [
        36: .return,
        48: .tab,
        49: .space,
        51: .delete,
        53: .escape,
        115: .home,
        116: .pageUp,
        117: .forwardDelete,
        119: .end,
        121: .pageDown,
        123: .leftArrow,
        124: .rightArrow,
        125: .downArrow,
        126: .upArrow
    ]

    public init?(commandChar: String, virtualKey: Int?, rawModifiers: Int?) {
        let raw = rawModifiers ?? 0
        // Bits above the documented AppKit mask (Shift/Option/Control/NoCommand) are used by
        // system window-tiling items for the Globe/Fn key; their display is not a plain chord.
        if raw & ~0xF != 0 { return nil }
        var parsed: Modifiers = []
        if raw & 0x1 != 0 { parsed.insert(.shift) }
        if raw & 0x2 != 0 { parsed.insert(.option) }
        if raw & 0x4 != 0 { parsed.insert(.control) }
        if raw & 0x8 == 0 { parsed.insert(.command) }

        if let virtualKey, let special = Self.specialKeysByVirtualKey[virtualKey] {
            self.key = ""
            self.specialKey = special
            self.modifiers = parsed
            return
        }
        guard commandChar.count == 1,
              let character = commandChar.first,
              Self.isPrintable(character) else {
            return nil
        }
        self.key = character.isLetter ? String(character).lowercased() : String(character)
        self.specialKey = nil
        self.modifiers = parsed
    }

    /// True for real key chords (Command/Control/Option/Shift or a special key) as opposed to
    /// AppKit glyph pseudo-equivalents such as the Dictation microphone character.
    public var isKeyboardChord: Bool {
        specialKey != nil || !modifiers.isEmpty
    }

    /// Symbol text such as `⇧⌘N`, `⌘⌫`, `⌥⌘⎋`.
    public var display: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        if let specialKey {
            result += Self.symbol(for: specialKey)
        } else {
            result += key.uppercased()
        }
        return result
    }

    private static func symbol(for key: SpecialKey) -> String {
        switch key {
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        case .escape: return "⎋"
        case .return: return "↩"
        case .tab: return "⇥"
        case .space: return "␣"
        case .delete: return "⌫"
        case .forwardDelete: return "⌦"
        case .home: return "↖"
        case .end: return "↘"
        case .pageUp: return "⇞"
        case .pageDown: return "⇟"
        }
    }

    /// Rejects control characters and Private Use Area scalars; AppKit reports arrows and
    /// Delete as PUA/control `AXMenuItemCmdChar` values and expects the virtual key instead.
    private static func isPrintable(_ character: Character) -> Bool {
        for scalar in character.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || value == 0x7F || (0xE000...0xF8FF).contains(value) {
                return false
            }
        }
        return true
    }
}

// MARK: - Menu nodes

/// One entry in a running application's menu bar snapshot.
public struct AppMenuNode: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case separator
        case item
        case submenu([AppMenuNode])
    }

    /// Stable identity inside one snapshot; it is the Accessibility tree path so a freshly read
    /// tree resolves the same item when the cached element has gone stale.
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let isChecked: Bool
    public let shortcut: AppMenuShortcut?
    public let kind: Kind

    public init(
        id: String,
        title: String,
        isEnabled: Bool = true,
        isChecked: Bool = false,
        shortcut: AppMenuShortcut? = nil,
        kind: Kind
    ) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.shortcut = shortcut
        self.kind = kind
    }

    public var isSeparator: Bool {
        if case .separator = kind { return true }
        return false
    }

    public var children: [AppMenuNode]? {
        if case .submenu(let children) = kind { return children }
        return nil
    }
}

// MARK: - Raw Accessibility description

public enum AppMenuRawRole: Equatable, Sendable {
    case menuBarItem
    case menu
    case menuItem
    case other
}

/// Minimal Accessibility menu item description fed into `AppMenuBuilder`. Kept separate from
/// `AXUIElement` so the filtering and tree transformation are pure and unit-testable.
public struct AppMenuRawItem: Equatable, Sendable {
    public var uid: String
    public var role: AppMenuRawRole
    public var title: String
    public var isEnabled: Bool
    public var commandChar: String
    public var commandVirtualKey: Int?
    public var commandModifiers: Int?
    public var markChar: String
    public var children: [AppMenuRawItem]

    public init(
        uid: String = "",
        role: AppMenuRawRole = .menuItem,
        title: String,
        isEnabled: Bool = true,
        commandChar: String = "",
        commandVirtualKey: Int? = nil,
        commandModifiers: Int? = nil,
        markChar: String = "",
        children: [AppMenuRawItem] = []
    ) {
        self.uid = uid
        self.role = role
        self.title = title
        self.isEnabled = isEnabled
        self.commandChar = commandChar
        self.commandVirtualKey = commandVirtualKey
        self.commandModifiers = commandModifiers
        self.markChar = markChar
        self.children = children
    }
}

// MARK: - Builder

/// Converts the raw Accessibility menu tree of one application into the value tree rendered by
/// the context-menu submenu.
///
/// Transformations:
/// - Drops the system Apple menu (global, slow to read, and contains sleep/restart/shutdown).
/// - Drops Option-key alternate items: AppKit exposes them in the AX tree even though the real
///   menu hides them until Option is held (same title repeated with the Option bit set).
/// - Turns empty-title `AXMenuItem`s without a submenu into separators, collapses consecutive
///   separators and trims leading/trailing ones. Empty-title containers (such as Finder's tag
///   picker) are dropped, as are non-`AXMenuItem` controls (Help search fields, radio groups).
/// - Drops empty submenus.
public enum AppMenuBuilder {
    public static let appleMenuTitle = "Apple"
    public static let maximumDepth = 12

    public static func build(from roots: [AppMenuRawItem]) -> [AppMenuNode] {
        var menus: [AppMenuNode] = []
        for (index, root) in roots.enumerated() {
            guard root.role == .menuBarItem else { continue }
            let title = normalizedTitle(root.title)
            guard !title.isEmpty, title != appleMenuTitle else { continue }
            let uid = root.uid.isEmpty ? "\(index)" : root.uid
            guard let menu = root.children.first(where: { $0.role == .menu }) else { continue }
            let items = convertMenuItems(menu.children, parentUID: uid, depth: 0)
            guard !items.isEmpty else { continue }
            menus.append(
                AppMenuNode(
                    id: uid,
                    title: title,
                    isEnabled: root.isEnabled,
                    isChecked: false,
                    shortcut: nil,
                    kind: .submenu(items)
                )
            )
        }
        return menus
    }

    private static func convertMenuItems(
        _ raw: [AppMenuRawItem],
        parentUID: String,
        depth: Int
    ) -> [AppMenuNode] {
        guard depth <= maximumDepth else { return [] }
        var nodes: [AppMenuNode] = []
        for (index, item) in raw.enumerated() {
            guard item.role == .menuItem else { continue }
            let uid = item.uid.isEmpty ? "\(parentUID).\(index)" : item.uid
            let title = normalizedTitle(item.title)
            if title.isEmpty {
                // A submenu or any non-menu children on an empty title is a hidden container,
                // not a separator (e.g. Finder's tags picker exposed as a radio group).
                if !item.children.isEmpty { continue }
                if nodes.isEmpty || nodes.last?.isSeparator == true { continue }
                nodes.append(
                    AppMenuNode(
                        id: uid,
                        title: "",
                        isEnabled: false,
                        isChecked: false,
                        shortcut: nil,
                        kind: .separator
                    )
                )
                continue
            }
            // AppKit exposes Option-key alternates in the AX tree; hide them like the real menu.
            if let modifiers = item.commandModifiers, modifiers & 0x2 != 0 { continue }

            if let menu = item.children.first(where: { $0.role == .menu }) {
                let children = convertMenuItems(menu.children, parentUID: uid, depth: depth + 1)
                guard !children.isEmpty else { continue }
                nodes.append(
                    AppMenuNode(
                        id: uid,
                        title: title,
                        isEnabled: item.isEnabled,
                        isChecked: false,
                        shortcut: nil,
                        kind: .submenu(children)
                    )
                )
            } else {
                let shortcut = AppMenuShortcut(
                    commandChar: item.commandChar,
                    virtualKey: item.commandVirtualKey,
                    rawModifiers: item.commandModifiers
                )
                let mark = item.markChar.trimmingCharacters(in: .whitespacesAndNewlines)
                nodes.append(
                    AppMenuNode(
                        id: uid,
                        title: title,
                        isEnabled: item.isEnabled,
                        isChecked: !mark.isEmpty,
                        shortcut: shortcut,
                        kind: .item
                    )
                )
            }
        }
        while nodes.last?.isSeparator == true {
            nodes.removeLast()
        }
        return nodes
    }

    private static func normalizedTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
