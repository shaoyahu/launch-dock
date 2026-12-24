import SwiftUI
import AppKit
import LaunchDockCore

/// Runtime availability check for the curated SF Symbol catalog: symbols missing from the
/// running macOS version are hidden from the picker and never rendered.
enum FolderIconAvailability {
    private static let available: Set<String> = Set(
        FolderIconCatalog.symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    )

    static let symbols: [String] = FolderIconCatalog.symbols.filter { available.contains($0) }

    static func resolve(_ icon: FolderIcon) -> FolderIcon? {
        guard let clean = icon.sanitized() else { return nil }
        if clean.kind == .symbol && !available.contains(clean.value) { return nil }
        return clean
    }
}

enum FolderIconPickerTab {
    case symbol
    case emoji
}

/// In-panel card for choosing a folder icon: SF Symbols with a color palette, or an emoji.
/// Every tap applies immediately to the folder (the header preview mirrors the model); tapping
/// outside the card, the close button, or Escape dismisses it.
struct FolderIconPickerCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: FolderOverlayState
    let folderID: UUID
    let onClose: () -> Void

    private let columns = Array(repeating: GridItem(.fixed(36), spacing: 5, alignment: .center), count: 5)

    private var currentIcon: FolderIcon? {
        model.config.library.folders[folderID]?.icon.flatMap { FolderIconAvailability.resolve($0) }
    }

    private var selectedSymbolName: String? {
        guard let icon = currentIcon, icon.kind == .symbol else { return nil }
        return icon.value
    }

    private var selectedEmoji: String? {
        guard let icon = currentIcon, icon.kind == .emoji else { return nil }
        return icon.value
    }

    var body: some View {
        VStack(spacing: 8) {
            headerRow

            Group {
                if state.iconTab == .symbol {
                    symbolPane
                } else {
                    emojiPane
                }
            }
            .frame(height: 176)
        }
        .padding(12)
        .frame(width: 230)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.98), Color.white.opacity(0.93)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 14, x: 0, y: 7)
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                tabButton(.symbol, title: L10n.t(.folderIconSymbols))
                tabButton(.emoji, title: L10n.t(.folderIconEmoji))
            }
            .padding(2)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            Spacer(minLength: 2)

            Button(action: resetIcon) {
                Text(L10n.t(.folderIconDefault))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(currentIcon == nil ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(
                            currentIcon == nil
                                ? Color.accentColor.opacity(0.14)
                                : Color.primary.opacity(0.06)
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            currentIcon == nil
                                ? Color.accentColor.opacity(0.4)
                                : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(DockPressStyle())
            .help(L10n.t(.folderIconDefault))
            .accessibilityLabel(L10n.t(.folderIconDefault))
            .accessibilityAddTraits(currentIcon == nil ? [.isSelected] : [])

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(DockPressStyle())
            .accessibilityLabel(L10n.t(.close))
        }
    }

    private func tabButton(_ tab: FolderIconPickerTab, title: String) -> some View {
        let selected = state.iconTab == tab
        return Button {
            withAnimation(PanelMotion.quickSwap) {
                state.iconTab = tab
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? Color.white : Color.clear))
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(selected ? 0.10 : 0), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: Symbols

    private var symbolPane: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 5) {
                        ForEach(FolderIconAvailability.symbols, id: \.self) { name in
                            let selected = selectedSymbolName == name
                            Button(action: { applySymbol(name) }) {
                                symbolTile(name: name, selected: selected)
                            }
                            .buttonStyle(DockPressStyle())
                            .accessibilityLabel(name)
                            .accessibilityAddTraits(selected ? [.isSelected] : [])
                            .id(name)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(height: 114)
                .onAppear {
                    guard let selected = selectedSymbolName else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(selected, anchor: .center)
                    }
                }
            }

            colorSwatches
        }
    }

    private func symbolTile(name: String, selected: Bool) -> some View {
        let color = Color(hex: FolderIconCatalog.colorHex(state.colorID))
        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? color : Color.primary.opacity(0.05))
            if selected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? Color.white : color)
        }
        .frame(width: 36, height: 36)
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selected ? color : Color.primary.opacity(0.06), lineWidth: selected ? 1.5 : 1)
        )
    }

    private var colorSwatches: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(24), spacing: 4, alignment: .center), count: 5),
            spacing: 4
        ) {
            ForEach(FolderIconCatalog.colors, id: \.id) { option in
                let selected = state.colorID == option.id
                Button(action: { selectColor(option.id) }) {
                    ZStack {
                        Circle()
                            .fill(Color(hex: option.hex))
                            .frame(width: 16, height: 16)
                        if selected {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.72), lineWidth: 1.5)
                                .frame(width: 22, height: 22)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DockPressStyle())
                .accessibilityLabel(L10n.t(option.nameKey))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .frame(width: 136)
    }

    // MARK: Emoji

    private var emojiPane: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(FolderIconCatalog.emojis, id: \.self) { emoji in
                        let selected = selectedEmoji == emoji
                        Button(action: { applyEmoji(emoji) }) {
                            Text(emoji)
                                .font(.system(size: 20))
                                .frame(width: 36, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(
                                            selected
                                                ? Color.accentColor.opacity(0.16)
                                                : Color.primary.opacity(0.04)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(
                                            selected ? Color.accentColor : Color.primary.opacity(0.05),
                                            lineWidth: selected ? 1.5 : 1
                                        )
                                )
                        }
                        .buttonStyle(DockPressStyle())
                        .accessibilityLabel(emoji)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .id(emoji)
                    }
                }
                .padding(.vertical, 1)
            }
            .onAppear {
                guard let selected = selectedEmoji else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(selected, anchor: .center)
                }
            }
        }
        .frame(height: 176)
    }

    // MARK: Actions

    private func applySymbol(_ name: String) {
        model.setFolderIcon(.symbol(name, color: state.colorID), for: folderID)
    }

    private func applyEmoji(_ emoji: String) {
        model.setFolderIcon(.emoji(emoji), for: folderID)
    }

    private func selectColor(_ id: String) {
        state.colorID = id
        if let icon = currentIcon, icon.kind == .symbol {
            model.setFolderIcon(.symbol(icon.value, color: id), for: folderID)
        }
    }

    private func resetIcon() {
        model.setFolderIcon(nil, for: folderID)
    }
}
