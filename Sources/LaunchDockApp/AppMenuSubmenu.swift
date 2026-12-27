import SwiftUI
import LaunchDockCore

/// Context-menu entry for a running application: a submenu mirroring the application's own
/// menu bar. The content observes `AppMenuStore`, so an open menu updates in place when the
/// background Accessibility read completes.
struct RunningAppMenuSubmenu: View {
    let model: AppModel
    let appID: String

    var body: some View {
        Menu(L10n.t(.contextAppMenu)) {
            AppMenuSubmenuContent(
                store: model.appMenus,
                appID: appID,
                onPick: { node in model.pressAppMenuItem(appID, node: node) }
            )
        }
    }
}

struct AppMenuSubmenuContent: View {
    @ObservedObject var store: AppMenuStore
    let appID: String
    let onPick: (AppMenuNode) -> Void

    var body: some View {
        switch store.state(for: appID) {
        case .ready(let menus):
            AppMenuNodeList(nodes: menus, onPick: onPick)
        case .loading:
            Button(L10n.t(.contextAppMenuLoading)) {}
                .disabled(true)
        case .unavailable:
            Button(L10n.t(.contextAppMenuUnavailable)) {}
                .disabled(true)
        }
    }
}

struct AppMenuNodeList: View {
    let nodes: [AppMenuNode]
    let onPick: (AppMenuNode) -> Void

    var body: some View {
        ForEach(nodes) { node in
            AppMenuNodeView(node: node, onPick: onPick)
        }
    }
}

struct AppMenuNodeView: View {
    let node: AppMenuNode
    let onPick: (AppMenuNode) -> Void

    var body: some View {
        switch node.kind {
        case .separator:
            Divider()
        case .submenu(let children):
            Menu(node.title) {
                AppMenuNodeList(nodes: children, onPick: onPick)
            }
            .disabled(!node.isEnabled)
        case .item:
            AppMenuItemView(node: node, onPick: onPick)
        }
    }
}

struct AppMenuItemView: View {
    let node: AppMenuNode
    let onPick: (AppMenuNode) -> Void

    var body: some View {
        if node.isChecked {
            Toggle(node.title, isOn: Binding(
                get: { node.isChecked },
                set: { _ in onPick(node) }
            ))
            .appMenuShortcut(node.shortcut)
            .disabled(!node.isEnabled)
        } else {
            Button(node.title) { onPick(node) }
                .appMenuShortcut(node.shortcut)
                .disabled(!node.isEnabled)
        }
    }
}

private extension View {
    /// Shows the app-defined shortcut at the trailing edge of the menu item via SwiftUI's
    /// native menu key-equivalent rendering. Pseudo-equivalents (for example the Dictation
    /// microphone glyph) are skipped.
    @ViewBuilder
    func appMenuShortcut(_ shortcut: AppMenuShortcut?) -> some View {
        if let shortcut, shortcut.isKeyboardChord, let key = shortcut.keyEquivalent {
            self.keyboardShortcut(key, modifiers: shortcut.eventModifiers)
        } else {
            self
        }
    }
}

extension AppMenuShortcut {
    var keyEquivalent: KeyEquivalent? {
        if let specialKey {
            switch specialKey {
            case .upArrow: return .upArrow
            case .downArrow: return .downArrow
            case .leftArrow: return .leftArrow
            case .rightArrow: return .rightArrow
            case .escape: return .escape
            case .return: return .return
            case .tab: return .tab
            case .space: return .space
            case .delete: return .delete
            case .forwardDelete: return .deleteForward
            case .home: return .home
            case .end: return .end
            case .pageUp: return .pageUp
            case .pageDown: return .pageDown
            }
        }
        guard key.count == 1, let character = key.first else { return nil }
        return KeyEquivalent(character)
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }
}
