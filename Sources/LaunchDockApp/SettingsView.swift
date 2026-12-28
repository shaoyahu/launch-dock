import SwiftUI
import AppKit
import LaunchDockCore

// MARK: - System-styled primitives

extension Color {
    /// Shared hex initializer used by folder icon colors in the panel views.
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

/// The bundle's own app icon, used in the sidebar header and About page.
/// Falls back to an SF Symbol tile when running unbundled (for example `swift run`).
struct AppIconView: View {
    var size: CGFloat = 30

    var body: some View {
        if let icon = NSApp?.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "dock.rectangle")
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                        .fill(Color.accentColor)
                )
        }
    }
}

/// Translucent source-list material for the settings sidebar.
struct SidebarMaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Small neutral capsule for secondary tags ("Experimental", "Primary", version).
struct SettingsTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
            .fixedSize()
    }
}

/// Green / orange status indicator paired with a text label elsewhere.
struct StatusDot: View {
    let ok: Bool

    var body: some View {
        Circle()
            .fill(ok ? Color.green : Color.orange)
            .frame(width: 7, height: 7)
    }
}

/// Section header row that shows a display name, primary badge and resolution.
struct DisplayHeader: View {
    let display: ScreenGeometry

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "display")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(display.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if display.isPrimary {
                SettingsTag(text: L10n.t(.primaryDisplay))
            }
            Spacer(minLength: 8)
            Text("\(Int(display.frame.width)) × \(Int(display.frame.height))")
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
    }
}

/// Section header row with a trailing item count.
struct CountHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            Text("\(count)")
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
    }
}

/// Miniature display outline showing which screen edge a dock lives on.
struct EdgePreview: View {
    let edge: Edge

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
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
                    .fill(Color.accentColor)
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
                    .fill(Color.accentColor)
                    .frame(width: 4)
                    .padding(.vertical, 5)
                    .padding(.trailing, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .bottom:
            VStack {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(height: 4)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .top:
            VStack {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(height: 4)
                    .padding(.horizontal, 6)
                    .padding(.top, 3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Form rows

/// Native switch row with optional secondary tag and tooltip.
struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var isEnabled: Bool = true
    var help: String?
    var badge: String?

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 6) {
                Text(title)
                if let badge {
                    SettingsTag(text: badge)
                }
            }
        }
        .toggleStyle(.switch)
        .disabled(!isEnabled)
        .help(help ?? title)
    }
}

/// Single-line slider row: label on the left, native slider and value on the right.
struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String

    private var valueText: String {
        "\(Int(value.rounded())) \(unit)"
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Slider(value: $value, in: range, step: step)
                    .frame(width: 220)
                    .accessibilityLabel(title)
                Text(valueText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)
            }
        } label: {
            Text(title)
        }
        .accessibilityElement(children: .contain)
    }
}

struct EmptyStateRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(text)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

struct PassiveFeatureRow: View {
    let title: String
    let available: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            if available {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.green)
                    .accessibilityLabel(L10n.t(.authorized))
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.t(.unauthorized))
            }
        }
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
        window.backgroundColor = .windowBackgroundColor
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
        // Start without keyboard focus on a control; Tab still reaches the sidebar and form.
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

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .docks: return "display"
        case .library: return "square.grid.2x2"
        case .about: return "info.circle"
        }
    }
}

final class SettingsNavigationState: ObservableObject {
    @Published var tab: SettingsTab = .general
}

// MARK: - Root

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let updater: UpdateController
    @StateObject private var nav = SettingsNavigationState()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            detail
        }
        .frame(minWidth: 900, minHeight: 620)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            model.refreshAccessibility()
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                AppIconView(size: 28)
                Text("LaunchDock")
                    .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 50)
            .padding(.bottom, 8)

            List(selection: $nav.tab) {
                ForEach(SettingsTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .tag(tab)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 6) {
                Divider()
                HStack(spacing: 6) {
                    StatusDot(ok: model.accessibilityTrusted)
                    Text(L10n.t(.accessibility))
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 4)
                    Text(model.accessibilityTrusted ? L10n.t(.authorized) : L10n.t(.unauthorized))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Text("v\(AppVersion.short) · MIT")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SidebarMaterialView().ignoresSafeArea())
    }

    // MARK: Detail

    private var detail: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(nav.tab.title)
                        .font(.system(size: 20, weight: .bold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 50)
                .padding(.top, 16)
                .padding(.bottom, 2)

                if !model.statusMessage.isEmpty {
                    statusBanner
                        .padding(.horizontal, 50)
                        .padding(.top, 6)
                        .padding(.bottom, 2)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                ZStack(alignment: .topLeading) {
                    pageContent
                        .id(nav.tab)
                        .transition(.opacity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeOut(duration: 0.16), value: nav.tab)
            }
            .animation(.easeOut(duration: 0.18), value: model.statusMessage.isEmpty)
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(model.statusMessage)
                .font(.system(size: 12.5))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Button {
                model.statusMessage = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t(.dismissMessage))
            .help(L10n.t(.dismissMessage))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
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
            AboutSettingsTab(updater: updater)
        }
    }
}

// MARK: - General

struct GeneralSettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section(L10n.t(.sectionStartup)) {
                SettingsToggleRow(
                    title: L10n.t(.launchAtLogin),
                    isOn: Binding(
                        get: { model.config.settings.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )
                SettingsToggleRow(
                    title: L10n.t(.showAllDocks),
                    isOn: Binding(
                        get: { model.config.settings.docksVisible },
                        set: { model.setDocksVisible($0) }
                    )
                )
            }

            Section(L10n.t(.sectionLanguage)) {
                LanguagePicker(
                    selection: model.config.settings.language,
                    onSelect: { model.setLanguage($0) }
                )
            }

            Section(L10n.t(.sectionFullscreen)) {
                FullscreenModePicker(
                    selection: model.config.settings.fullscreenMode,
                    onSelect: { model.setFullscreenMode($0) }
                )
            }

            Section(L10n.t(.sectionHotkey)) {
                SettingsToggleRow(
                    title: L10n.t(.enableGlobalHotkey),
                    isOn: Binding(
                        get: { model.config.settings.hotkey.enabled },
                        set: { model.setHotkeyEnabled($0) }
                    )
                )
                HotkeyPicker(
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

            Section(L10n.t(.sectionFullDock)) {
                AccessibilityRow(model: model)
                SettingsToggleRow(
                    title: L10n.t(.notificationBadges),
                    isOn: Binding(
                        get: { model.config.settings.experimentalBadgesEnabled },
                        set: { model.setBadgesEnabled($0) }
                    ),
                    help: L10n.t(.notificationBadgesHelp),
                    badge: L10n.t(.experimentalBadge)
                )
                SettingsToggleRow(
                    title: L10n.t(.windowAvoidance),
                    isOn: Binding(
                        get: { model.config.settings.windowAvoidanceEnabled },
                        set: { model.setWindowAvoidanceEnabled($0) }
                    ),
                    help: L10n.t(.windowAvoidanceHelp)
                )
                PassiveFeatureRow(
                    title: L10n.t(.minimizeAndRestore),
                    available: model.accessibilityTrusted
                )
            }

            Section(L10n.t(.sectionNativeDock)) {
                SettingsToggleRow(
                    title: L10n.t(.deepHideSystemDock),
                    isOn: Binding(
                        get: { model.config.settings.nativeDockDeepHide },
                        set: { model.setNativeDockDeepHide($0) }
                    ),
                    help: L10n.t(.deepHideHelp),
                    badge: L10n.t(.experimentalBadge)
                )
            }
        }
        .formStyle(.grouped)
    }
}

/// Segmented language picker (System / English / Simplified Chinese).
struct LanguagePicker: View {
    let selection: LanguagePreference
    let onSelect: (LanguagePreference) -> Void

    var body: some View {
        Picker("", selection: Binding(
            get: { selection },
            set: { onSelect($0) }
        )) {
            ForEach(LanguagePreference.allCases, id: \.self) { language in
                Text(language == .system ? L10n.t(.systemLanguage) : language.displayName)
                    .tag(language)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityLabel(L10n.t(.sectionLanguage))
    }
}

/// Segmented full-screen behavior picker.
struct FullscreenModePicker: View {
    let selection: FullscreenMode
    let onSelect: (FullscreenMode) -> Void

    var body: some View {
        Picker("", selection: Binding(
            get: { selection },
            set: { onSelect($0) }
        )) {
            ForEach(FullscreenMode.allCases, id: \.self) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityLabel(L10n.t(.sectionFullscreen))
    }
}

/// Segmented global hotkey preset picker.
struct HotkeyPicker: View {
    let current: HotkeyConfig
    let isEnabled: Bool
    let onSelect: (HotkeyConfig) -> Void

    private var selectedIndex: Int? {
        HotkeyConfig.presets.firstIndex { preset in
            preset.keyCode == current.keyCode && preset.modifiers == current.modifiers
        }
    }

    var body: some View {
        Picker("", selection: Binding<Int?>(
            get: { selectedIndex },
            set: { newValue in
                guard let newValue, newValue >= 0, newValue < HotkeyConfig.presets.count else { return }
                onSelect(HotkeyConfig.presets[newValue])
            }
        )) {
            ForEach(Array(HotkeyConfig.presets.enumerated()), id: \.offset) { index, preset in
                Text(preset.displayString).tag(Optional(index))
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(L10n.t(.sectionHotkey))
    }
}

struct AccessibilityRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.t(.accessibilityPermission))
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                StatusDot(ok: model.accessibilityTrusted)
                Text(model.accessibilityTrusted ? L10n.t(.axAuthorized) : L10n.t(.axUnauthorized))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if !model.accessibilityTrusted {
                Button(L10n.t(.requestPermission)) {
                    model.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
            }
            Button(L10n.t(.recheckPermission)) {
                model.refreshAccessibility()
            }
            .buttonStyle(.bordered)
        }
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
        Form {
            if model.displays.isEmpty {
                Section {
                    EmptyStateRow(icon: "display", text: L10n.t(.noDisplaysDetected))
                }
            }
            ForEach(model.displays, id: \.uuid) { display in
                let docks = model.config.displays[display.uuid]?.docks ?? []
                if docks.isEmpty {
                    Section {
                        EmptyStateRow(icon: "rectangle.dashed", text: L10n.t(.noDockOnDisplay))
                    } header: {
                        DisplayHeader(display: display)
                    }
                    Section {
                        AddDockRow(model: model, displayUUID: display.uuid)
                    }
                } else {
                    ForEach(Array(docks.enumerated()), id: \.element.id) { index, dock in
                        DockEditorView(
                            model: model,
                            displayUUID: display.uuid,
                            dockID: dock.id,
                            index: index,
                            displayHeader: index == 0 ? display : nil
                        ) {
                            state.copySource = DockRef(displayUUID: display.uuid, dockID: dock.id)
                        }
                    }
                    if docks.count < 4 {
                        Section {
                            AddDockRow(model: model, displayUUID: display.uuid)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $state.copySource) { source in
            CopyDockSheet(model: model, source: source) {
                state.copySource = nil
            }
        }
    }
}

struct AddDockRow: View {
    @ObservedObject var model: AppModel
    let displayUUID: String

    var body: some View {
        HStack {
            Button {
                _ = model.addDock(displayUUID: displayUUID)
            } label: {
                Label(L10n.t(.addDock), systemImage: "plus")
            }
            .buttonStyle(.bordered)
            Spacer(minLength: 0)
        }
    }
}

struct DockRef: Identifiable {
    let displayUUID: String
    let dockID: UUID
    var id: String { displayUUID + "|" + dockID.uuidString }
}

struct DockEditorView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let index: Int
    let displayHeader: ScreenGeometry?
    let onCopy: () -> Void

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var badgesAvailable: Bool {
        model.config.settings.experimentalBadgesEnabled && model.accessibilityTrusted
    }

    @ViewBuilder
    var body: some View {
        if let dock {
            Section {
                headerRow(dock)
                edgeRow(dock)
                SettingsSliderRow(
                    title: L10n.t(.edgeDistance),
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
                    unit: "pt"
                )
            } header: {
                if let displayHeader {
                    DisplayHeader(display: displayHeader)
                }
            }

            Section(L10n.t(.stripSection)) {
                SettingsSliderRow(
                    title: L10n.t(.stripHeight),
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
                    unit: "pt"
                )
                SettingsSliderRow(
                    title: L10n.t(.iconSize),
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
                    unit: "pt"
                )
                SettingsSliderRow(
                    title: L10n.t(.iconSpacing),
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
                    unit: "pt"
                )
                SettingsSliderRow(
                    title: L10n.t(.magnification),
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
                    unit: "%"
                )
            }

            Section(L10n.t(.panelSection)) {
                panelSizeSlider(dock)
                SettingsSliderRow(
                    title: L10n.t(.iconSize),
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
                    unit: "pt"
                )
                SettingsSliderRow(
                    title: L10n.t(.iconSpacing),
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
                    unit: "pt"
                )
            }

            Section(L10n.t(.behavior)) {
                behaviorRow(dock)
            }

            Section {
                PinnedEditorView(model: model, displayUUID: displayUUID, dockID: dockID, dock: dock)
            } header: {
                CountHeader(title: L10n.t(.pinnedItems), count: dock.pinned.count)
            }
        }
    }

    private func headerRow(_ dock: DockConfig) -> some View {
        HStack(spacing: 12) {
            EdgePreview(edge: dock.edge)
            Text("\(dock.edge.displayName) Dock")
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                onCopy()
            } label: {
                Label(L10n.t(.copyTo), systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            Button(role: .destructive) {
                model.removeDock(displayUUID: displayUUID, dockID: dockID)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.bordered)
            .help(L10n.t(.deleteThisDock))
            .accessibilityLabel(L10n.t(.deleteThisDock))
        }
    }

    private func edgeRow(_ dock: DockConfig) -> some View {
        LabeledContent {
            Picker("", selection: Binding(
                get: { dock.edge },
                set: { newValue in
                    _ = model.setDockEdge(displayUUID: displayUUID, dockID: dockID, edge: newValue)
                }
            )) {
                ForEach(Edge.allCases, id: \.self) { edge in
                    Text(edge.displayName).tag(edge)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 260)
        } label: {
            Text(L10n.t(.dockEdge))
        }
    }

    private func panelSizeSlider(_ dock: DockConfig) -> some View {
        let isVertical = dock.edge.isVertical
        let range: ClosedRange<Double> = isVertical ? 360...760 : 240...720
        return SettingsSliderRow(
            title: L10n.t(isVertical ? .panelWidth : .panelHeight),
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
            unit: "pt"
        )
    }

    @ViewBuilder
    private func behaviorRow(_ dock: DockConfig) -> some View {
        SettingsToggleRow(
            title: L10n.t(.showLabels),
            isOn: Binding(
                get: { dock.appearance.showLabels },
                set: { newValue in
                    model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                        $0.appearance.showLabels = newValue
                    }
                }
            )
        )
        SettingsToggleRow(
            title: L10n.t(.hideInFullscreen),
            isOn: Binding(
                get: { dock.behavior.hideInFullscreen },
                set: { newValue in
                    model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                        $0.behavior.hideInFullscreen = newValue
                    }
                }
            )
        )
        SettingsToggleRow(
            title: L10n.t(.autoHide),
            isOn: Binding(
                get: { dock.behavior.autoHide },
                set: { newValue in
                    model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                        $0.behavior.autoHide = newValue
                    }
                }
            )
        )
        SettingsToggleRow(
            title: L10n.t(.runningIndicators),
            isOn: Binding(
                get: { dock.behavior.showRunningIndicators },
                set: { newValue in
                    model.updateDock(displayUUID: displayUUID, dockID: dockID) {
                        $0.behavior.showRunningIndicators = newValue
                    }
                }
            )
        )
        SettingsToggleRow(
            title: L10n.t(.notificationBadges),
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
        SettingsToggleRow(
            title: L10n.t(.minimizedWindows),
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
        Group {
            if dock.pinned.isEmpty {
                HStack {
                    Text(L10n.t(.empty))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else {
                ForEach(Array(dock.pinned.enumerated()), id: \.offset) { index, item in
                    pinRow(item, index: index)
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
            }
            .menuStyle(.button)
            .fixedSize()
            .help(L10n.t(.addPinnedItem))
        }
    }

    private func pinRow(_ item: PinnedItem, index: Int) -> some View {
        HStack(spacing: 10) {
            pinIcon(item)
                .frame(width: 20, height: 20)
            Text(pinTitle(item))
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Button {
                    model.movePin(displayUUID: displayUUID, dockID: dockID, from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .frame(width: 24, height: 24)
                        .foregroundStyle(index > 0 ? Color.secondary : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .help(L10n.t(.moveUp))
                .accessibilityLabel(L10n.t(.moveUp))

                Button {
                    model.movePin(displayUUID: displayUUID, dockID: dockID, from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .frame(width: 24, height: 24)
                        .foregroundStyle(index < dock.pinned.count - 1 ? Color.secondary : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.borderless)
                .disabled(index >= dock.pinned.count - 1)
                .help(L10n.t(.moveDown))
                .accessibilityLabel(L10n.t(.moveDown))

                Button {
                    model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
                } label: {
                    Image(systemName: "minus.circle")
                        .frame(width: 24, height: 24)
                        .foregroundStyle(item != .launcher ? Color.secondary : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.borderless)
                .disabled(item == .launcher)
                .help(L10n.t(.remove))
                .accessibilityLabel(L10n.t(.remove))
            }
            .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder
    private func pinIcon(_ item: PinnedItem) -> some View {
        switch item {
        case .launcher:
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        case .app(let bundleID):
            if let app = model.config.library.apps[bundleID] {
                Image(nsImage: model.icon(for: app))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        case .folder(let folderID):
            if model.config.library.folders[folderID] != nil {
                FolderIconView(model: model, folderID: folderID, size: 20)
            } else {
                Image(systemName: "folder.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
        case .trash:
            Image(nsImage: model.trashIcon())
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
        case .separator:
            Image(systemName: "minus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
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
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t(.copyDockTitle))
                    .font(.system(size: 17, weight: .semibold))
                Text("\(sourceDisplayName) · \(sourceEdge?.displayName ?? "")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                        if index > 0 {
                            Divider()
                        }
                        CopyTargetRow(
                            target: target,
                            selected: state.targetKey == target.id
                        ) {
                            state.targetKey = target.id
                            state.message = ""
                        }
                    }
                }
            }
            .frame(maxHeight: 260)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            if !state.message.isEmpty {
                Text(state.message)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Spacer()
                Button(L10n.t(.cancelButton)) {
                    onClose()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                Button(L10n.t(.copyButton)) {
                    perform(overwrite: false)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(targets.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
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

struct CopyTargetRow: View {
    let target: CopyTarget
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(target.displayName)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if target.occupied {
                    SettingsTag(text: L10n.t(.existingDockChip))
                }
                Text(target.edge.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(target.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        Form {
            Section {
                HStack(spacing: 0) {
                    StatColumn(value: "\(model.config.library.apps.count)", label: L10n.t(.statsApps))
                    Divider().frame(height: 34)
                    StatColumn(value: "\(model.config.library.pages.count)", label: L10n.t(.statsPages))
                    Divider().frame(height: 34)
                    StatColumn(value: "\(model.config.library.folders.count)", label: L10n.t(.statsFolders))
                }
            }

            Section(L10n.t(.sectionMaintenance)) {
                SettingsToggleRow(
                    title: L10n.t(.showBackgroundApps),
                    isOn: Binding(
                        get: { model.config.settings.showBackgroundApps },
                        set: { model.setShowBackgroundApps($0) }
                    ),
                    help: L10n.t(.showBackgroundAppsHelp)
                )
                HStack(spacing: 8) {
                    Button {
                        model.scanApps()
                    } label: {
                        Label(L10n.t(.menuRescanApps), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.scanInProgress)

                    Button {
                        state.showImportConfirm = true
                    } label: {
                        Label(L10n.t(.menuImportLaunchpad), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.importInProgress)

                    if model.scanInProgress || model.importInProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                }
            }

            Section {
                if missing.isEmpty {
                    EmptyStateRow(icon: "checkmark.circle", text: L10n.t(.noMissingApps))
                } else {
                    ForEach(missing, id: \.id) { app in
                        missingRow(app)
                    }
                }
            } header: {
                CountHeader(title: L10n.t(.sectionMissingApps), count: missing.count)
            }

            Section {
                if folders.isEmpty {
                    EmptyStateRow(icon: "folder", text: L10n.t(.noFoldersYet))
                } else {
                    ForEach(folders, id: \.id) { folder in
                        folderRow(folder)
                    }
                }
            } header: {
                CountHeader(title: L10n.t(.sectionFolders), count: folders.count)
            }
        }
        .formStyle(.grouped)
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
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 13))
                Text(app.bundleID)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                model.removeMissingApp(app.bundleID)
            } label: {
                Text(L10n.t(.remove))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.bordered)
        }
    }

    private func folderRow(_ folder: AppFolder) -> some View {
        HStack(spacing: 10) {
            FolderIconView(model: model, folderID: folder.id, size: 22)
                .frame(width: 24, height: 24)
            TextField(L10n.t(.folderNamePlaceholder), text: Binding(
                get: { model.config.library.folders[folder.id]?.name ?? folder.name },
                set: { model.renameFolder(folder.id, to: $0) }
            ))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .frame(width: 200)
            Text(L10n.t(folder.appIDs.count == 1 ? .folderAppCountOne : .folderAppCountMany, "\(folder.appIDs.count)"))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button(role: .destructive) {
                model.dissolveFolder(folder.id)
            } label: {
                Text(L10n.t(.dissolveButton))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.bordered)
        }
    }
}

struct StatColumn: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

// MARK: - About

struct AboutSettingsTab: View {
    @ObservedObject var updater: UpdateController

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    AppIconView(size: 104)
                    Text("LaunchDock")
                        .font(.system(size: 22, weight: .bold))
                    Text(L10n.t(.aboutTagline))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 6) {
                        SettingsTag(text: "v\(AppVersion.short)")
                        SettingsTag(text: "MIT")
                        SettingsTag(text: "macOS 14+")
                    }
                    if updater.isAvailable {
                        Button {
                            updater.checkForUpdates()
                        } label: {
                            Label(L10n.t(.checkForUpdates), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .disabled(!updater.canCheckForUpdates)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            InfoSection(
                title: L10n.t(.aboutPermissionsDataTitle),
                rows: [
                    ("lock.shield", L10n.t(.aboutRowNoTelemetry)),
                    ("eye.slash", L10n.t(.aboutRowNoScreenRecording)),
                    ("hand.raised", L10n.t(.aboutRowAccessibilityOnDemand)),
                    ("doc.text.magnifyingglass", L10n.t(.aboutRowLegacyReadOnly))
                ]
            )

            InfoSection(
                title: L10n.t(.aboutKnownLimitsTitle),
                rows: [
                    ("rectangle.dashed", L10n.t(.aboutRowFullscreenHeuristic)),
                    ("bell.badge", L10n.t(.aboutRowBadgeUndocumented)),
                    ("arrow.down.to.line", L10n.t(.aboutRowAutoHideEstimate)),
                    ("rectangle.inset.filled", L10n.t(.aboutRowWindowAvoidanceAX)),
                    ("lock.open", L10n.t(.aboutRowNoPrivateAPI))
                ]
            )

            InfoSection(
                title: L10n.t(.aboutDistributionTitle),
                rows: [
                    ("shippingbox", L10n.t(.aboutRowNoNotarization)),
                    ("arrow.triangle.2.circlepath", L10n.t(.aboutRowUpgrade)),
                    ("checkmark.seal", L10n.t(.aboutRowOpenSource))
                ]
            )
        }
        .formStyle(.grouped)
    }
}

struct InfoSection: View {
    let title: String
    let rows: [(icon: String, text: String)]

    var body: some View {
        Section(title) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: row.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(row.text)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
