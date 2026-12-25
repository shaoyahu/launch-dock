import SwiftUI
import AppKit
import LaunchDockCore

// MARK: - Palette & primitives

enum LC {
    static let paper = Color(hex: 0xF6F2E9)
    static let paperDeep = Color(hex: 0xEDE6D8)
    static let card = Color.white
    static let ink = Color(hex: 0x171A1F)
    static let inkSoft = Color(hex: 0x50545C)
    static let accent = Color(hex: 0xD9482B)
    /// Darker vermilion: AA (5.1:1) with paper text and on white.
    static let accentInk = Color(hex: 0xB93A20)
    static let green = Color(hex: 0x1E7A4D)
    static let amber = Color(hex: 0x96560A)
    static let hairline = Color(hex: 0x171A1F, alpha: 0.12)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

extension Font {
    static func lcSerif(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static func lcKicker(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .heavy, design: .rounded)
    }
}

struct DockGlyph: View {
    var size: CGFloat = 30

    var body: some View {
        let unit = size / 32
        HStack(alignment: .bottom, spacing: 3 * unit) {
            RoundedRectangle(cornerRadius: 1.6 * unit).fill(LC.ink).frame(width: 4 * unit, height: 10 * unit)
            RoundedRectangle(cornerRadius: 1.6 * unit).fill(LC.ink).frame(width: 4 * unit, height: 17 * unit)
            RoundedRectangle(cornerRadius: 1.6 * unit).fill(LC.accent).frame(width: 4 * unit, height: 23 * unit)
            RoundedRectangle(cornerRadius: 1.6 * unit).fill(LC.ink).frame(width: 4 * unit, height: 13 * unit)
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: 9 * unit, style: .continuous).fill(LC.ink.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 9 * unit, style: .continuous).stroke(LC.ink.opacity(0.14), lineWidth: 1))
    }
}

struct DottedPaperBackground: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 26
            var x: CGFloat = spacing / 2
            while x < size.width {
                var y: CGFloat = spacing / 2
                while y < size.height {
                    let rect = CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)
                    context.fill(Path(ellipseIn: rect), with: .color(LC.ink.opacity(0.07)))
                    y += spacing
                }
                x += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LC.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(LC.hairline, lineWidth: 1)
        )
        .shadow(color: LC.ink.opacity(0.08), radius: 0, x: 3, y: 3)
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(LC.hairline)
            .frame(height: 1)
            .padding(.leading, 14)
    }
}

struct SettingsSection<Content: View>: View {
    let index: String
    let title: String
    var trailing: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Text(index)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(LC.accentInk)
                Text(title)
                    .font(.lcKicker(11))
                    .tracking(1.8)
                    .foregroundStyle(LC.inkSoft)
                Rectangle()
                    .fill(LC.hairline)
                    .frame(height: 1)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(LC.inkSoft)
                        .monospacedDigit()
                }
            }
            content()
        }
    }
}

struct TagChip: View {
    let text: String
    var filled: Bool = false
    var accent: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(filled ? LC.paper : (accent ? LC.accentInk : LC.ink))
            .background(
                Capsule().fill(filled ? LC.ink : (accent ? LC.accent.opacity(0.12) : Color.white))
            )
            .overlay(
                Capsule().stroke(filled ? Color.clear : (accent ? LC.accent.opacity(0.35) : LC.hairline), lineWidth: 1)
            )
    }
}

struct FieldLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18)
                .foregroundStyle(LC.inkSoft)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(LC.ink)
        }
    }
}

struct EmptyStateRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LC.inkSoft)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(LC.inkSoft)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

// MARK: - Controls

struct DockSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                Capsule(style: .continuous)
                    .fill(configuration.isOn ? LC.accentInk : LC.ink.opacity(0.16))
                    .frame(width: 42, height: 24)
                    .overlay(
                        Circle()
                            .fill(Color.white)
                            .frame(width: 18, height: 18)
                            .shadow(color: LC.ink.opacity(0.28), radius: 1, x: 0, y: 1)
                            .offset(x: configuration.isOn ? 9 : -9)
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? L10n.t(.toggleOn) : L10n.t(.toggleOff))
    }
}

struct SwitchRow: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    var isEnabled: Bool = true
    var help: String?
    var badge: String?

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 22)
                    .foregroundStyle(LC.ink)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LC.ink)
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(LC.accentInk)
                        .background(Capsule().fill(LC.accent.opacity(0.12)))
                        .overlay(Capsule().stroke(LC.accent.opacity(0.3), lineWidth: 1))
                }
            }
        }
        .toggleStyle(DockSwitchToggleStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.42)
        .help(help ?? title)
    }
}

struct ToggleChip: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    var isEnabled: Bool = true
    var help: String?

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(isOn ? LC.paper : LC.inkSoft)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isOn ? LC.ink : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isOn ? Color.clear : LC.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
        .help(help ?? title)
    }
}

/// Wraps toggle chips onto as many rows as the card needs (English labels overflow one row).
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth: CGFloat
        if let width = proposal.width, width.isFinite {
            maxWidth = width
        } else {
            maxWidth = .greatestFiniteMagnitude
        }
        return arrangement(subviews: subviews, maxWidth: maxWidth).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width > 0 ? bounds.width : .greatestFiniteMagnitude
        let result = arrangement(subviews: subviews, maxWidth: maxWidth)
        for (subview, origin) in zip(subviews, result.origins) {
            let size = subview.sizeThatFits(.unspecified)
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
        }
    }

    private func arrangement(subviews: Subviews, maxWidth: CGFloat) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widestRow = max(widestRow, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widestRow, height: y + rowHeight), origins)
    }
}

struct DockButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case accent
        case outline
        case ghost
        case danger
    }

    var kind: Kind = .primary
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 10 : 14)
            .frame(height: compact ? 26 : 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(border, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary, .accent: return LC.paper
        case .outline, .ghost: return LC.ink
        case .danger: return LC.accentInk
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return LC.ink
        case .accent: return LC.accentInk
        case .outline: return LC.card
        case .ghost: return Color.clear
        case .danger: return Color.white
        }
    }

    private var border: Color {
        switch kind {
        case .primary, .accent, .ghost: return Color.clear
        case .outline: return LC.ink.opacity(0.24)
        case .danger: return LC.accentInk.opacity(0.32)
        }
    }
}

extension View {
    func dockButton(_ kind: DockButtonStyle.Kind = .primary, compact: Bool = false) -> some View {
        buttonStyle(DockButtonStyle(kind: kind, compact: compact))
    }
}

struct DashedAddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(LC.inkSoft)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.6 : 0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(LC.ink.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct IconActionButton: View {
    let systemImage: String
    let help: String
    var tint: Color = LC.inkSoft
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isEnabled ? tint : tint.opacity(0.35))
                .frame(width: 24, height: 24)
                .background(Circle().fill(LC.ink.opacity(isEnabled ? 0.06 : 0.03)))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Window controller

final class SettingsWindowController: NSWindowController {
    init(model: AppModel, updater: UpdateController) {
        let root = SettingsView(model: model, updater: updater)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = L10n.t(.settingsWindowTitle)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(srgbRed: 0.965, green: 0.949, blue: 0.914, alpha: 1)
        window.setContentSize(NSSize(width: 1020, height: 720))
        window.minSize = NSSize(width: 900, height: 620)
        window.isReleasedWhenClosed = false
        // LaunchDock is an accessory app: keep the settings window on whichever Space is active
        // when it is shown (including full-screen Spaces) instead of leaving it behind on the
        // Space where it was created, and never let app deactivation hide it.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Keeps the window title in sync when the user switches UI language.
    func refreshLocalization() {
        window?.title = L10n.t(.settingsWindowTitle)
    }

    /// Brings an existing settings window back to a visible position after displays are
    /// connected, disconnected or rearranged while it was open.
    func screenConfigurationDidChange() {
        guard let window, window.isVisible, !window.isMiniaturized else { return }
        let screens = NSScreen.screens
        // Leave a window that still fits on a connected screen exactly where the user put it.
        if screens.contains(where: { $0.visibleFrame.contains(window.frame) }) { return }
        if let target = NSScreen.main ?? screens.first {
            center(window, on: target)
        }
    }

    private func center(_ window: NSWindow, on screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(
            x: round(visible.midX - size.width / 2),
            y: round(visible.midY - size.height / 2)
        )
        window.setFrameOrigin(origin)
    }

    func show() {
        guard let window else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen {
            center(window, on: screen)
        } else {
            window.center()
        }
        // A window left minimized (or transparent by an interrupted fade) must still come back.
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        // Accessory apps are not automatically brought forward by makeKeyAndOrderFront alone.
        NSApp.activate(ignoringOtherApps: true)
        let wasVisible = window.isVisible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasVisible && !reduceMotion && window.alphaValue >= 1 {
            window.alphaValue = 0
        } else {
            window.alphaValue = 1
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if !wasVisible && !reduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }, completionHandler: { [weak window] in
                // A cancelled or interrupted fade must never leave the window invisible.
                DispatchQueue.main.async {
                    window?.alphaValue = 1
                }
            })
        } else {
            window.alphaValue = 1
        }
        // Start without keyboard focus on a control; Tab still reaches our custom focus ring.
        window.makeFirstResponder(nil)
    }
}

// MARK: - Navigation

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case docks
    case library
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.t(.tabGeneral)
        case .docks: return L10n.t(.tabDocks)
        case .library: return L10n.t(.tabLibrary)
        case .about: return L10n.t(.tabAbout)
        }
    }

    var kicker: String {
        switch self {
        case .general: return "GENERAL"
        case .docks: return "DISPLAYS & DOCKS"
        case .library: return "LIBRARY"
        case .about: return "ABOUT"
        }
    }

    var index: String {
        switch self {
        case .general: return "01"
        case .docks: return "02"
        case .library: return "03"
        case .about: return "04"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .docks: return "display"
        case .library: return "square.grid.2x2"
        case .about: return "info.circle"
        }
    }
}

final class SettingsNavigationState: ObservableObject {
    @Published var tab: SettingsTab = .general
    @Published var hovered: SettingsTab?
}


// MARK: - Root

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let updater: UpdateController
    @StateObject private var nav = SettingsNavigationState()
    @FocusState private var focusedTab: SettingsTab?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ZStack {
                LC.paper
                DottedPaperBackground()
                VStack(spacing: 0) {
                    pageHeader
                    ScrollView {
                        pageContent
                            .padding(.horizontal, 30)
                            .padding(.top, 6)
                            .padding(.bottom, 34)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(nav.tab)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 10)),
                                removal: .opacity
                            ))
                    }
                    if !model.statusMessage.isEmpty {
                        statusBar
                    }
                }
            }
            .background(LC.paper)
        }
        .frame(minWidth: 900, minHeight: 620)
        .ignoresSafeArea(.container, edges: .top)
        .animation(.easeOut(duration: 0.22), value: nav.tab)
        .onAppear {
            model.refreshAccessibility()
            // Do not leave the first nav item visually focused the moment the window opens.
            DispatchQueue.main.async { focusedTab = nil }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DockGlyph(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("LaunchDock")
                        .font(.lcSerif(20, .heavy))
                        .foregroundStyle(LC.ink)
                    Text(L10n.t(.sidebarSubtitle))
                        .font(.lcKicker(9))
                        .tracking(2.2)
                        .foregroundStyle(LC.inkSoft)
                }
            }
            .padding(.top, 52)
            .padding(.horizontal, 18)

            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    sidebarButton(tab)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 30)

            Spacer(minLength: 16)

            VStack(alignment: .leading, spacing: 10) {
                Rectangle()
                    .fill(LC.ink.opacity(0.12))
                    .frame(height: 1)
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.accessibilityTrusted ? LC.green : LC.amber)
                        .frame(width: 7, height: 7)
                    Text(L10n.t(.accessibility))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LC.ink)
                    Spacer()
                    Text(model.accessibilityTrusted ? L10n.t(.authorized) : L10n.t(.unauthorized))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(model.accessibilityTrusted ? LC.green : LC.amber)
                }
                Text("v\(AppVersion.short) · MIT")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LC.inkSoft.opacity(0.85))
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
        .frame(width: 236)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(LC.paperDeep)
        .overlay(alignment: .trailing) {
            Rectangle().fill(LC.ink.opacity(0.10)).frame(width: 1)
        }
    }

    private func sidebarButton(_ tab: SettingsTab) -> some View {
        let active = nav.tab == tab
        let hovered = nav.hovered == tab
        return Button {
            nav.tab = tab
        } label: {
            HStack(spacing: 10) {
                Text(tab.index)
                    .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(active ? LC.accent : LC.inkSoft.opacity(0.8))
                    .frame(width: 16, alignment: .leading)
                Image(systemName: tab.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(tab.title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                Spacer(minLength: 0)
                if active {
                    Circle()
                        .fill(LC.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(active ? LC.paper : LC.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? LC.ink : (hovered ? LC.ink.opacity(0.07) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focusedTab, equals: tab)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(LC.accent, lineWidth: 2)
                .padding(1)
                .opacity(focusedTab == tab ? 1 : 0)
                .allowsHitTesting(false)
        )
        .onHover { inside in
            if inside {
                nav.hovered = tab
            } else if nav.hovered == tab {
                nav.hovered = nil
            }
        }
    }

    // MARK: Header

    private var pageHeader: some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(nav.tab.kicker)
                    .font(.lcKicker(10))
                    .tracking(2.2)
                    .foregroundStyle(LC.accentInk)
                Text(nav.tab.title)
                    .font(.lcSerif(36, .bold))
                    .foregroundStyle(LC.ink)
            }
            Spacer(minLength: 8)
            Text(nav.tab.index)
                .font(.lcSerif(68, .heavy))
                .foregroundStyle(LC.accent.opacity(0.20))
                .offset(y: 10)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 30)
        .padding(.top, 42)
        .padding(.bottom, 12)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(LC.accent)
                .frame(width: 6, height: 6)
            Text(model.statusMessage)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 8)
            Button {
                model.statusMessage = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(LC.paper.opacity(0.78))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t(.dismissMessage))
        }
        .foregroundStyle(LC.paper)
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(LC.ink)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch nav.tab {
        case .general:
            GeneralSettingsTab(model: model)
        case .docks:
            DocksSettingsTab(model: model)
        case .library:
            LibrarySettingsTab(model: model)
        case .about:
            AboutSettingsTab(model: model, updater: updater)
        }
    }
}

// MARK: - General

struct GeneralSettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsSection(index: "01", title: L10n.t(.sectionStartup)) {
                SettingsCard {
                    SwitchRow(
                        title: L10n.t(.launchAtLogin),
                        systemImage: "power",
                        isOn: Binding(
                            get: { model.config.settings.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                    RowDivider()
                    SwitchRow(
                        title: L10n.t(.showAllDocks),
                        systemImage: "rectangle.stack",
                        isOn: Binding(
                            get: { model.config.settings.docksVisible },
                            set: { model.setDocksVisible($0) }
                        )
                    )
                }
            }

            SettingsSection(index: "02", title: L10n.t(.sectionLanguage)) {
                SettingsCard {
                    LanguageChips(
                        selection: model.config.settings.language,
                        onSelect: { model.setLanguage($0) }
                    )
                }
            }

            SettingsSection(index: "03", title: L10n.t(.sectionFullscreen)) {
                FullscreenModeTiles(
                    selection: model.config.settings.fullscreenMode,
                    onSelect: { mode in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                            model.setFullscreenMode(mode)
                        }
                    }
                )
            }

            SettingsSection(index: "04", title: L10n.t(.sectionHotkey)) {
                SettingsCard {
                    SwitchRow(
                        title: L10n.t(.enableGlobalHotkey),
                        systemImage: "command",
                        isOn: Binding(
                            get: { model.config.settings.hotkey.enabled },
                            set: { model.setHotkeyEnabled($0) }
                        )
                    )
                    RowDivider()
                    HotkeyChips(
                        current: model.config.settings.hotkey,
                        isEnabled: model.config.settings.hotkey.enabled,
                        onSelect: { preset in
                            model.updateSettings { settings in
                                settings.hotkey.keyCode = preset.keyCode
                                settings.hotkey.modifiers = preset.modifiers
                            }
                        }
                    )
                }
            }

            SettingsSection(
                index: "05",
                title: L10n.t(.sectionFullDock),
                trailing: model.accessibilityTrusted ? L10n.t(.axAuthorized) : L10n.t(.axUnauthorized)
            ) {
                SettingsCard {
                    AccessibilityRow(model: model)
                    RowDivider()
                    SwitchRow(
                        title: L10n.t(.notificationBadges),
                        systemImage: "bell.badge",
                        isOn: Binding(
                            get: { model.config.settings.experimentalBadgesEnabled },
                            set: { model.setBadgesEnabled($0) }
                        ),
                        help: L10n.t(.notificationBadgesHelp),
                        badge: L10n.t(.experimentalBadge)
                    )
                    RowDivider()
                    SwitchRow(
                        title: L10n.t(.windowAvoidance),
                        systemImage: "rectangle.inset.filled",
                        isOn: Binding(
                            get: { model.config.settings.windowAvoidanceEnabled },
                            set: { model.setWindowAvoidanceEnabled($0) }
                        ),
                        help: L10n.t(.windowAvoidanceHelp)
                    )
                    RowDivider()
                    PassiveFeatureRow(
                        title: L10n.t(.minimizeAndRestore),
                        systemImage: "minus.rectangle",
                        available: model.accessibilityTrusted
                    )
                }
            }

            SettingsSection(index: "06", title: L10n.t(.sectionNativeDock)) {
                SettingsCard {
                    SwitchRow(
                        title: L10n.t(.deepHideSystemDock),
                        systemImage: "eye.slash",
                        isOn: Binding(
                            get: { model.config.settings.nativeDockDeepHide },
                            set: { model.setNativeDockDeepHide($0) }
                        ),
                        help: L10n.t(.deepHideHelp),
                        badge: L10n.t(.experimentalBadge)
                    )
                }
            }
        }
    }
}

/// Language selector chips (System / English / Simplified Chinese). Switching applies immediately.
struct LanguageChips: View {
    let selection: LanguagePreference
    let onSelect: (LanguagePreference) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(LanguagePreference.allCases, id: \.self) { language in
                let active = language == selection
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        onSelect(language)
                    }
                } label: {
                    Text(language == .system ? L10n.t(.systemLanguage) : language.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(active ? LC.paper : LC.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(active ? LC.accentInk : Color.white)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(active ? Color.clear : LC.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

struct FullscreenModeTiles: View {
    let selection: FullscreenMode
    let onSelect: (FullscreenMode) -> Void

    private var modes: [FullscreenMode] { FullscreenMode.allCases }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(modes, id: \.self) { mode in
                let active = selection == mode
                Button {
                    onSelect(mode)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: icon(for: mode))
                                .font(.system(size: 14, weight: .bold))
                                .frame(width: 26, height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(active ? LC.paper.opacity(0.16) : LC.ink.opacity(0.06))
                                )
                            Spacer()
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .heavy))
                                    .foregroundStyle(LC.accent)
                            }
                        }
                        Text(mode.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(active ? LC.paper : LC.ink)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(active ? LC.ink : LC.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(active ? Color.clear : LC.hairline, lineWidth: 1)
                    )
                    .shadow(color: LC.ink.opacity(active ? 0.16 : 0.08), radius: 0, x: 3, y: 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func icon(for mode: FullscreenMode) -> String {
        switch mode {
        case .auto: return "wand.and.rays"
        case .alwaysPinned: return "pin"
        case .edgeOnly: return "rectangle.rightthird.inset.filled"
        }
    }
}

struct HotkeyChips: View {
    let current: HotkeyConfig
    let isEnabled: Bool
    let onSelect: (HotkeyConfig) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(HotkeyConfig.presets.enumerated()), id: \.offset) { _, preset in
                let active = preset.keyCode == current.keyCode && preset.modifiers == current.modifiers
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        onSelect(preset)
                    }
                } label: {
                    Text(preset.displayString)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? LC.paper : LC.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(active ? LC.accentInk : Color.white)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(active ? Color.clear : LC.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .opacity(isEnabled ? 1 : 0.4)
        .disabled(!isEnabled)
    }
}

struct AccessibilityRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 22)
                .foregroundStyle(LC.ink)
            Text(L10n.t(.accessibilityPermission))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LC.ink)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle()
                    .fill(model.accessibilityTrusted ? LC.green : LC.amber)
                    .frame(width: 6, height: 6)
                Text(model.accessibilityTrusted ? L10n.t(.authorized) : L10n.t(.unauthorized))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(model.accessibilityTrusted ? LC.green : LC.amber)
            }
            if !model.accessibilityTrusted {
                Button(L10n.t(.requestPermission)) {
                    model.requestAccessibility()
                }
                .dockButton(.accent, compact: true)
            }
            Button(L10n.t(.recheckPermission)) {
                model.refreshAccessibility()
            }
            .dockButton(.outline, compact: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct PassiveFeatureRow: View {
    let title: String
    let systemImage: String
    let available: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 22)
                .foregroundStyle(LC.ink)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LC.ink)
            Spacer(minLength: 8)
            Image(systemName: available ? "checkmark.circle.fill" : "lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(available ? LC.green : LC.inkSoft.opacity(0.55))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - Docks

final class DocksSettingsState: ObservableObject {
    @Published var copySource: DockRef?
}

struct DocksSettingsTab: View {
    @ObservedObject var model: AppModel
    @StateObject private var state = DocksSettingsState()

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if model.displays.isEmpty {
                SettingsCard {
                    EmptyStateRow(icon: "display", text: L10n.t(.noDisplaysDetected))
                }
            }
            ForEach(model.displays, id: \.uuid) { display in
                let profile = model.config.displays[display.uuid]
                VStack(alignment: .leading, spacing: 12) {
                    displayHeader(display)
                    if let docks = profile?.docks, !docks.isEmpty {
                        ForEach(Array(docks.enumerated()), id: \.element.id) { index, dock in
                            DockEditorView(
                                model: model,
                                displayUUID: display.uuid,
                                dockID: dock.id,
                                index: index
                            ) {
                                state.copySource = DockRef(displayUUID: display.uuid, dockID: dock.id)
                            }
                        }
                    } else {
                        SettingsCard {
                            EmptyStateRow(icon: "rectangle.dashed", text: L10n.t(.noDockOnDisplay))
                        }
                    }
                    if (profile?.docks.count ?? 0) < 4 {
                        Button {
                            _ = model.addDock(displayUUID: display.uuid)
                        } label: {
                            Label(L10n.t(.addDock), systemImage: "plus")
                        }
                        .buttonStyle(DashedAddButtonStyle())
                    }
                }
            }
        }
        .sheet(item: $state.copySource) { source in
            CopyDockSheet(model: model, source: source) {
                state.copySource = nil
            }
        }
    }

    private func displayHeader(_ display: ScreenGeometry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "display")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(LC.paper)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LC.ink))
            Text(display.name)
                .font(.lcSerif(21, .bold))
                .foregroundStyle(LC.ink)
                .lineLimit(1)
            if display.isPrimary {
                TagChip(text: L10n.t(.primaryDisplay), accent: true)
            }
            Spacer(minLength: 8)
            Text("\(Int(display.frame.width)) × \(Int(display.frame.height))")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(LC.inkSoft)
        }
    }
}

struct DockRef: Identifiable {
    let displayUUID: String
    let dockID: UUID
    var id: String { displayUUID + "|" + dockID.uuidString }
}

struct EdgePreview: View {
    let edge: Edge

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LC.ink.opacity(0.06))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(LC.ink.opacity(0.22), lineWidth: 1)
            bar
        }
        .frame(width: 42, height: 30)
    }

    @ViewBuilder
    private var bar: some View {
        switch edge {
        case .left:
            HStack {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LC.accentInk)
                    .frame(width: 4)
                    .padding(.vertical, 5)
                    .padding(.leading, 3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .right:
            HStack {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LC.accentInk)
                    .frame(width: 4)
                    .padding(.vertical, 5)
                    .padding(.trailing, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .bottom:
            VStack {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LC.accentInk)
                    .frame(height: 4)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .top:
            VStack {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LC.accentInk)
                    .frame(height: 4)
                    .padding(.horizontal, 6)
                    .padding(.top, 3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct EdgeSelector: View {
    let selection: Edge
    let onSelect: (Edge) -> Void

    private var edges: [Edge] { [.left, .right, .bottom, .top] }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(edges, id: \.self) { edge in
                let active = edge == selection
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        onSelect(edge)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: arrow(for: edge))
                            .font(.system(size: 9.5, weight: .heavy))
                        Text(edge.displayName)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(active ? LC.paper : LC.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? LC.ink : Color.white)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(active ? Color.clear : LC.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func arrow(for edge: Edge) -> String {
        switch edge {
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .bottom: return "arrow.down"
        case .top: return "arrow.up"
        }
    }
}

struct TickRuler: View {
    let count: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<max(count, 2), id: \.self) { i in
                if i > 0 { Spacer(minLength: 0) }
                Rectangle()
                    .fill(LC.ink.opacity(i == 0 || i == max(count, 2) - 1 ? 0.38 : 0.18))
                    .frame(width: 1, height: i == 0 || i == max(count, 2) - 1 ? 6 : 4)
            }
        }
        .frame(height: 6)
        .padding(.horizontal, 3)
    }
}

struct DockSliderRow: View {
    let title: String
    let systemImage: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let tickCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(LC.inkSoft)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(LC.ink)
                Spacer(minLength: 8)
                Text("\(Int(value)) \(unit)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LC.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(LC.ink.opacity(0.07)))
            }
            Slider(value: $value, in: range, step: step)
                .tint(LC.accentInk)
            TickRuler(count: tickCount)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

struct DockEditorView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let index: Int
    let onCopy: () -> Void

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var badgesAvailable: Bool {
        model.config.settings.experimentalBadgesEnabled && model.accessibilityTrusted
    }

    var body: some View {
        if let dock {
            SettingsCard {
                header(dock)
                RowDivider()
                HStack(spacing: 10) {
                    FieldLabel(title: L10n.t(.dockEdge), systemImage: "rectangle.dashed")
                        .frame(width: 86, alignment: .leading)
                    EdgeSelector(selection: dock.edge) { newValue in
                        _ = model.setDockEdge(displayUUID: displayUUID, dockID: dockID, edge: newValue)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                RowDivider()
                DockSliderRow(
                    title: L10n.t(.edgeDistance),
                    systemImage: "arrow.left.and.right",
                    value: Binding(
                        get: { dock.appearance.edgeMargin },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.edgeMargin = DockAppearance.clampMargin(newValue)
                            }
                        }
                    ),
                    range: 0...40,
                    step: 1,
                    unit: "pt",
                    tickCount: 9
                )
                RowDivider()
                appearanceSection(L10n.t(.stripSection), systemImage: "dock.rectangle")
                DockSliderRow(
                    title: L10n.t(.stripHeight),
                    systemImage: "rectangle.compress.vertical",
                    value: Binding(
                        get: { dock.appearance.stripHeight },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.stripHeight = DockAppearance.clampStripHeight(newValue)
                            }
                        }
                    ),
                    range: 64...160,
                    step: 4,
                    unit: "pt",
                    tickCount: 9
                )
                DockSliderRow(
                    title: L10n.t(.iconSize),
                    systemImage: "square.resize",
                    value: Binding(
                        get: { dock.appearance.iconSize },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.iconSize = DockAppearance.clampIcon(newValue)
                            }
                        }
                    ),
                    range: 32...72,
                    step: 4,
                    unit: "pt",
                    tickCount: 9
                )
                DockSliderRow(
                    title: L10n.t(.iconSpacing),
                    systemImage: "rectangle.split.3x1",
                    value: Binding(
                        get: { dock.appearance.spacing },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.spacing = DockAppearance.clampSpacing(newValue)
                            }
                        }
                    ),
                    range: 0...32,
                    step: 2,
                    unit: "pt",
                    tickCount: 9
                )
                DockSliderRow(
                    title: L10n.t(.magnification),
                    systemImage: "plus.magnifyingglass",
                    value: Binding(
                        get: { dock.appearance.magnification * 100 },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.magnification = DockAppearance.clampMagnification(newValue / 100)
                            }
                        }
                    ),
                    range: 0...100,
                    step: 10,
                    unit: "%",
                    tickCount: 11
                )
                RowDivider()
                appearanceSection(L10n.t(.panelSection), systemImage: "macwindow")
                panelSizeSlider(dock)
                DockSliderRow(
                    title: L10n.t(.iconSize),
                    systemImage: "square.resize",
                    value: Binding(
                        get: { dock.appearance.panelIconSize },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.panelIconSize = DockAppearance.clampPanelIconSize(newValue)
                            }
                        }
                    ),
                    range: 36...80,
                    step: 2,
                    unit: "pt",
                    tickCount: 9
                )
                DockSliderRow(
                    title: L10n.t(.iconSpacing),
                    systemImage: "square.grid.2x2",
                    value: Binding(
                        get: { dock.appearance.panelSpacing },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.panelSpacing = DockAppearance.clampPanelSpacing(newValue)
                            }
                        }
                    ),
                    range: 2...28,
                    step: 2,
                    unit: "pt",
                    tickCount: 9
                )
                RowDivider()
                behaviorRow(dock)
                RowDivider()
                PinnedEditorView(model: model, displayUUID: displayUUID, dockID: dockID, dock: dock)
            }
        }
    }

    private func appearanceSection(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 0) {
            FieldLabel(title: title, systemImage: systemImage)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 1)
    }

    private func panelSizeSlider(_ dock: DockConfig) -> some View {
        let isVertical = dock.edge.isVertical
        let range: ClosedRange<Double> = isVertical ? 360...760 : 240...720
        return DockSliderRow(
            title: L10n.t(isVertical ? .panelWidth : .panelHeight),
            systemImage: isVertical ? "arrow.left.and.right" : "arrow.up.and.down",
            value: Binding(
                get: { isVertical ? dock.appearance.panelWidth : dock.appearance.panelHeight },
                set: { newValue in
                    model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                        if isVertical {
                            $0.appearance.panelWidth = DockAppearance.clampPanelWidth(newValue)
                        } else {
                            $0.appearance.panelHeight = DockAppearance.clampPanelHeight(newValue)
                        }
                    }
                }
            ),
            range: range,
            step: 20,
            unit: "pt",
            tickCount: 9
        )
    }

    private func header(_ dock: DockConfig) -> some View {
        HStack(spacing: 12) {
            EdgePreview(edge: dock.edge)
            VStack(alignment: .leading, spacing: 2) {
                Text("DOCK \(String(format: "%02d", index + 1))")
                    .font(.lcKicker(9))
                    .tracking(1.8)
                    .foregroundStyle(LC.accentInk)
                Text("\(dock.edge.displayName) Dock")
                    .font(.lcSerif(19, .bold))
                    .foregroundStyle(LC.ink)
            }
            Spacer(minLength: 8)
            Button {
                onCopy()
            } label: {
                Label(L10n.t(.copyTo), systemImage: "doc.on.doc")
            }
            .dockButton(.outline, compact: true)
            IconActionButton(systemImage: "trash", help: L10n.t(.deleteThisDock), tint: LC.accentInk) {
                model.removeDock(displayUUID: displayUUID, dockID: dockID)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }

    private func behaviorRow(_ dock: DockConfig) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldLabel(title: L10n.t(.behavior), systemImage: "switch.2")
            ChipFlowLayout(spacing: 8) {
                ToggleChip(
                    title: L10n.t(.showLabels),
                    systemImage: "tag",
                    isOn: Binding(
                        get: { dock.appearance.showLabels },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.appearance.showLabels = newValue
                            }
                        }
                    )
                )
                ToggleChip(
                    title: L10n.t(.hideInFullscreen),
                    systemImage: "rectangle.inset.topright.filled",
                    isOn: Binding(
                        get: { dock.behavior.hideInFullscreen },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.behavior.hideInFullscreen = newValue
                            }
                        }
                    )
                )
                ToggleChip(
                    title: L10n.t(.autoHide),
                    systemImage: "arrow.down.to.line",
                    isOn: Binding(
                        get: { dock.behavior.autoHide },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.behavior.autoHide = newValue
                            }
                        }
                    )
                )
                ToggleChip(
                    title: L10n.t(.runningIndicators),
                    systemImage: "circle.fill",
                    isOn: Binding(
                        get: { dock.behavior.showRunningIndicators },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.behavior.showRunningIndicators = newValue
                            }
                        }
                    )
                )
                ToggleChip(
                    title: L10n.t(.notificationBadges),
                    systemImage: "bell.badge",
                    isOn: Binding(
                        get: { dock.behavior.showBadges },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.behavior.showBadges = newValue
                            }
                        }
                    ),
                    isEnabled: badgesAvailable,
                    help: badgesAvailable ? L10n.t(.notificationBadges) : L10n.t(.badgesUnavailableHelp)
                )
                ToggleChip(
                    title: L10n.t(.minimizedWindows),
                    systemImage: "minus.rectangle",
                    isOn: Binding(
                        get: { dock.behavior.showMinimizedWindows },
                        set: { newValue in
                            model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                                $0.behavior.showMinimizedWindows = newValue
                            }
                        }
                    ),
                    isEnabled: model.accessibilityTrusted,
                    help: model.accessibilityTrusted
                        ? L10n.t(.minimizedWindows)
                        : L10n.t(.minimizedWindowsUnavailableHelp)
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

struct PinnedEditorView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let dock: DockConfig

    private var folders: [AppFolder] {
        model.config.library.folders.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var apps: [AppItem] {
        model.config.library.apps.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FieldLabel(title: L10n.t(.pinnedItems), systemImage: "pin")
                Spacer(minLength: 4)
                Text("\(dock.pinned.count)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LC.inkSoft)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(LC.ink.opacity(0.07)))
            }
            if dock.pinned.isEmpty {
                Text(L10n.t(.empty))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LC.inkSoft)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(dock.pinned.enumerated()), id: \.offset) { index, item in
                        pinRow(item, index: index)
                    }
                }
            }
            Menu {
                if !dock.pinned.contains(.launcher) {
                    Button(L10n.t(.launcherEntry)) {
                        model.addPin(displayUUID: displayUUID, dockID: dockID, item: .launcher)
                    }
                }
                if !folders.isEmpty {
                    Menu(L10n.t(.folder)) {
                        ForEach(folders) { folder in
                            Button(folder.name) {
                                model.addPin(displayUUID: displayUUID, dockID: dockID, item: .folder(folder.id))
                            }
                        }
                    }
                }
                if !apps.isEmpty {
                    Menu(L10n.t(.appsMenu)) {
                        ForEach(apps) { app in
                            Button(app.name) {
                                model.addPin(displayUUID: displayUUID, dockID: dockID, item: .app(app.bundleID))
                            }
                        }
                    }
                }
                if !dock.pinned.contains(.trash) {
                    Button(L10n.t(.trash)) {
                        model.addPin(displayUUID: displayUUID, dockID: dockID, item: .trash)
                    }
                }
                Divider()
                Button(L10n.t(.spacer)) {
                    model.addPin(displayUUID: displayUUID, dockID: dockID, item: .separator)
                }
            } label: {
                Label(L10n.t(.addPinnedItem), systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LC.inkSoft)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(LC.ink.opacity(0.26), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func pinRow(_ item: PinnedItem, index: Int) -> some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(LC.inkSoft.opacity(0.8))
                .frame(width: 18, alignment: .leading)
            pinIcon(item)
                .frame(width: 20, height: 20)
            Text(pinTitle(item))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(LC.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            IconActionButton(systemImage: "arrow.up", help: L10n.t(.moveUp), isEnabled: index > 0) {
                model.movePin(displayUUID: displayUUID, dockID: dockID, from: index, to: index - 1)
            }
            IconActionButton(systemImage: "arrow.down", help: L10n.t(.moveDown), isEnabled: index < dock.pinned.count - 1) {
                model.movePin(displayUUID: displayUUID, dockID: dockID, from: index, to: index + 1)
            }
            IconActionButton(systemImage: "xmark", help: L10n.t(.remove), tint: LC.accentInk, isEnabled: item != .launcher) {
                model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LC.paper.opacity(0.55))
        )
    }

    @ViewBuilder
    private func pinIcon(_ item: PinnedItem) -> some View {
        switch item {
        case .launcher:
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LC.accentInk)
        case .app(let bundleID):
            if let app = model.config.library.apps[bundleID] {
                Image(nsImage: model.icon(for: app))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LC.inkSoft)
            }
        case .folder(let folderID):
            if model.config.library.folders[folderID] != nil {
                FolderIconView(model: model, folderID: folderID, size: 20)
            } else {
                Image(systemName: "folder.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LC.accentInk)
            }
        case .trash:
            Image(nsImage: model.trashIcon())
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
        case .separator:
            Image(systemName: "minus")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(LC.inkSoft)
        }
    }

    private func pinTitle(_ item: PinnedItem) -> String {
        switch item {
        case .launcher:
            return L10n.t(.launcherEntry)
        case .app(let bundleID):
            return model.config.library.apps[bundleID]?.name ?? bundleID
        case .folder(let folderID):
            return model.config.library.folders[folderID]?.name ?? L10n.t(.folder)
        case .trash:
            return L10n.t(.trash)
        case .separator:
            return L10n.t(.spacer)
        }
    }
}

struct CopyTarget: Identifiable {
    let displayUUID: String
    let displayName: String
    let edge: Edge
    let occupied: Bool
    var id: String { "\(displayUUID)|\(edge.rawValue)" }
    var label: String {
        "\(displayName) · \(edge.displayName)\(occupied ? L10n.t(.copyTargetOccupiedSuffix) : "")"
    }
}

final class CopyDockState: ObservableObject {
    @Published var targetKey: String = ""
    @Published var showConflict = false
    @Published var message: String = ""
}

struct CopyDockSheet: View {
    @ObservedObject var model: AppModel
    let source: DockRef
    let onClose: () -> Void

    @StateObject private var state = CopyDockState()

    private var targets: [CopyTarget] {
        var result: [CopyTarget] = []
        for display in model.displays {
            let occupiedEdges = Set(model.config.displays[display.uuid]?.docks.map(\.edge) ?? [])
            for edge in Edge.allCases {
                if display.uuid == source.displayUUID && edge == sourceEdge { continue }
                result.append(CopyTarget(displayUUID: display.uuid, displayName: display.name, edge: edge, occupied: occupiedEdges.contains(edge)))
            }
        }
        return result
    }

    private var sourceEdge: Edge? {
        model.config.displays[source.displayUUID]?.docks.first(where: { $0.id == source.dockID })?.edge
    }

    private var sourceDisplayName: String {
        model.displays.first(where: { $0.uuid == source.displayUUID })?.name ?? L10n.t(.displayFallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t(.copyDockTitle))
                        .font(.lcSerif(26, .bold))
                        .foregroundStyle(LC.ink)
                    Text("\(sourceDisplayName) · \(sourceEdge?.displayName ?? "")")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(LC.inkSoft)
                }
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(LC.ink.opacity(0.07)))
                        .foregroundStyle(LC.ink)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(L10n.t(.close))
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(targets) { target in
                        let selected = state.targetKey == target.id
                        Button {
                            state.targetKey = target.id
                            state.message = ""
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(selected ? LC.accentInk : LC.inkSoft.opacity(0.7))
                                Text(target.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(LC.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if target.occupied {
                                    TagChip(text: L10n.t(.existingDockChip), accent: true)
                                }
                                Text(target.edge.displayName)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(LC.inkSoft)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? LC.card : LC.card.opacity(0.5))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? LC.ink.opacity(0.4) : LC.hairline, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 260)

            if !state.message.isEmpty {
                Text(state.message)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LC.accentInk)
            }

            HStack(spacing: 8) {
                Spacer()
                Button(L10n.t(.cancelButton)) {
                    onClose()
                }
                .dockButton(.ghost)
                Button(L10n.t(.copyButton)) {
                    perform(overwrite: false)
                }
                .dockButton(.primary)
                .keyboardShortcut(.defaultAction)
                .disabled(targets.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(LC.paper)
        .onAppear {
            if state.targetKey.isEmpty {
                state.targetKey = targets.first?.id ?? ""
            }
        }
        .alert(L10n.t(.copyConflictTitle), isPresented: $state.showConflict) {
            Button(L10n.t(.cancelButton), role: .cancel) {}
            Button(L10n.t(.overwriteButton), role: .destructive) {
                perform(overwrite: true)
            }
        } message: {
            Text(L10n.t(.copyConflictMessage))
        }
    }

    private func perform(overwrite: Bool) {
        guard let target = targets.first(where: { $0.id == state.targetKey }) else { return }
        let result = model.copyDock(
            sourceDisplayUUID: source.displayUUID,
            sourceDockID: source.dockID,
            targetDisplayUUID: target.displayUUID,
            targetEdge: target.edge,
            overwrite: overwrite
        )
        switch result {
        case .success:
            onClose()
        case .conflict:
            state.showConflict = true
        case .sourceMissing, .invalid:
            state.message = L10n.t(.copyInvalidLocation)
        }
    }
}

// MARK: - Library

final class LibrarySettingsState: ObservableObject {
    @Published var showImportConfirm = false
}

struct LibrarySettingsTab: View {
    @ObservedObject var model: AppModel
    @StateObject private var state = LibrarySettingsState()

    private var missing: [AppItem] {
        model.config.library.apps.values
            .filter(\.isMissing)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var folders: [AppFolder] {
        model.config.library.folders.values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                StatTile(value: "\(model.config.library.apps.count)", label: L10n.t(.statsApps))
                StatTile(value: "\(model.config.library.pages.count)", label: L10n.t(.statsPages))
                StatTile(value: "\(model.config.library.folders.count)", label: L10n.t(.statsFolders), accent: true)
            }

            SettingsSection(index: "01", title: L10n.t(.sectionMaintenance)) {
                SettingsCard {
                    SwitchRow(
                        title: L10n.t(.showBackgroundApps),
                        systemImage: "menubar.rectangle",
                        isOn: Binding(
                            get: { model.config.settings.showBackgroundApps },
                            set: { model.setShowBackgroundApps($0) }
                        ),
                        help: L10n.t(.showBackgroundAppsHelp)
                    )
                    RowDivider()
                    HStack(spacing: 10) {
                        Button {
                            model.scanApps()
                        } label: {
                            Label(L10n.t(.menuRescanApps), systemImage: "arrow.clockwise")
                        }
                        .dockButton(.primary)
                        .disabled(model.scanInProgress)

                        Button {
                            state.showImportConfirm = true
                        } label: {
                            Label(L10n.t(.menuImportLaunchpad), systemImage: "square.and.arrow.down")
                        }
                        .dockButton(.outline)
                        .disabled(model.importInProgress)

                        if model.scanInProgress || model.importInProgress {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }

            SettingsSection(index: "02", title: L10n.t(.sectionMissingApps), trailing: "\(missing.count)") {
                SettingsCard {
                    if missing.isEmpty {
                        EmptyStateRow(icon: "checkmark.seal", text: L10n.t(.noMissingApps))
                    } else {
                        ForEach(Array(missing.enumerated()), id: \.element.id) { index, app in
                            if index > 0 { RowDivider() }
                            missingRow(app)
                        }
                    }
                }
            }

            SettingsSection(index: "03", title: L10n.t(.sectionFolders), trailing: "\(folders.count)") {
                SettingsCard {
                    if folders.isEmpty {
                        EmptyStateRow(icon: "folder", text: L10n.t(.noFoldersYet))
                    } else {
                        ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                            if index > 0 { RowDivider() }
                            folderRow(folder)
                        }
                    }
                }
            }
        }
        .alert(L10n.t(.importConfirmTitle), isPresented: $state.showImportConfirm) {
            Button(L10n.t(.cancelButton), role: .cancel) {}
            Button(L10n.t(.importButton), role: .destructive) { model.importLaunchpadLayout() }
        } message: {
            Text(L10n.t(.importConfirmMessageCleanInstall))
        }
    }

    private func missingRow(_ app: AppItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "questionmark.app.dashed")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 22)
                .foregroundStyle(LC.inkSoft)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LC.ink)
                Text(app.bundleID)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(LC.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L10n.t(.remove)) {
                model.removeMissingApp(app.bundleID)
            }
            .dockButton(.danger, compact: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func folderRow(_ folder: AppFolder) -> some View {
        HStack(spacing: 10) {
            FolderIconView(model: model, folderID: folder.id, size: 22)
                .frame(width: 24, height: 24)
            TextField(L10n.t(.folderNamePlaceholder), text: Binding(
                get: { model.config.library.folders[folder.id]?.name ?? folder.name },
                set: { model.renameFolder(folder.id, to: $0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(LC.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LC.paper.opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(LC.hairline, lineWidth: 1))
            .frame(maxWidth: 220)
            Text(L10n.t(folder.appIDs.count == 1 ? .folderAppCountOne : .folderAppCountMany, "\(folder.appIDs.count)"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(LC.inkSoft)
                .monospacedDigit()
            Spacer(minLength: 8)
            Button(L10n.t(.dissolveButton)) {
                model.dissolveFolder(folder.id)
            }
            .dockButton(.danger, compact: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var accent: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.lcSerif(40, .bold))
                .monospacedDigit()
                .foregroundStyle(accent ? LC.accentInk : LC.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.lcKicker(10))
                .tracking(1.8)
                .foregroundStyle(LC.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LC.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(LC.hairline, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Rectangle()
                .fill(accent ? LC.accent : LC.ink.opacity(0.18))
                .frame(width: 18, height: 3)
                .padding(12)
        }
        .shadow(color: LC.ink.opacity(0.08), radius: 0, x: 3, y: 3)
    }
}

// MARK: - About

struct AboutSettingsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard {
                HStack(alignment: .center, spacing: 20) {
                    DockGlyph(size: 68)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("LaunchDock")
                            .font(.lcSerif(44, .heavy))
                            .foregroundStyle(LC.ink)
                        Text(L10n.t(.aboutTagline))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(LC.inkSoft)
                        HStack(spacing: 6) {
                            TagChip(text: "v\(AppVersion.short)", filled: true)
                            TagChip(text: "MIT", accent: true)
                            TagChip(text: "macOS 14+")
                        }
                    }
                    Spacer(minLength: 0)
                    if updater.isAvailable {
                        Button {
                            updater.checkForUpdates()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text(L10n.t(.checkForUpdates))
                            }
                        }
                        .dockButton(.outline, compact: true)
                        .disabled(!updater.canCheckForUpdates)
                    }
                }
                .padding(22)
            }

            InfoCard(
                index: "01",
                title: L10n.t(.aboutPermissionsDataTitle),
                rows: [
                    ("lock.shield", L10n.t(.aboutRowNoTelemetry)),
                    ("eye.slash", L10n.t(.aboutRowNoScreenRecording)),
                    ("hand.raised", L10n.t(.aboutRowAccessibilityOnDemand)),
                    ("doc.text.magnifyingglass", L10n.t(.aboutRowLegacyReadOnly))
                ]
            )

            InfoCard(
                index: "02",
                title: L10n.t(.aboutKnownLimitsTitle),
                rows: [
                    ("rectangle.dashed", L10n.t(.aboutRowFullscreenHeuristic)),
                    ("bell.badge", L10n.t(.aboutRowBadgeUndocumented)),
                    ("arrow.down.to.line", L10n.t(.aboutRowAutoHideEstimate)),
                    ("rectangle.inset.filled", L10n.t(.aboutRowWindowAvoidanceAX)),
                    ("lock.open", L10n.t(.aboutRowNoPrivateAPI))
                ]
            )

            InfoCard(
                index: "03",
                title: L10n.t(.aboutDistributionTitle),
                rows: [
                    ("shippingbox", L10n.t(.aboutRowNoNotarization)),
                    ("arrow.triangle.2.circlepath", L10n.t(.aboutRowUpgrade)),
                    ("checkmark.seal", L10n.t(.aboutRowOpenSource))
                ]
            )
        }
    }
}

struct InfoCard: View {
    let index: String
    let title: String
    let rows: [(icon: String, text: String)]

    var body: some View {
        SettingsSection(index: index, title: title) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { RowDivider() }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: row.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 20)
                                .foregroundStyle(LC.accentInk)
                            Text(row.text)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(LC.inkSoft)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }
}
