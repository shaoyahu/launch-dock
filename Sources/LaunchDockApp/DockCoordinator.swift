import Foundation
import AppKit
import LaunchDockCore

final class DockCoordinator {
    let model: AppModel
    let logger: AppLogger

    private var instances: [String: DockInstance] = [:]
    private var fullscreenUUIDs: Set<String> = []
    private var nativePrefs: NativeDockPrefs = .defaults
    private let fullscreenMonitor: FullscreenMonitor
    private let nativeDockMonitor: NativeDockMonitor
    private let windowAvoidance: WindowAvoidanceService
    private var prefsTimer: Timer?
    private var started = false
    private var lastAccessibilityTrusted = false

    init(model: AppModel, logger: AppLogger) {
        self.model = model
        self.logger = logger
        self.fullscreenMonitor = FullscreenMonitor(displaysProvider: { [weak model] in model?.displays ?? [] })
        self.nativeDockMonitor = NativeDockMonitor(screensProvider: { [weak model] in model?.displays ?? [] })
        self.windowAvoidance = WindowAvoidanceService(logger: logger)
        self.fullscreenMonitor.onChange = { [weak self] set in self?.handleFullscreenChange(set) }
        self.fullscreenMonitor.onSpaceSettled = { [weak self] in self?.handleSpaceSettled() }
        self.nativeDockMonitor.onChange = { [weak self] in
            // Async so monitor updates triggered from refreshAll never re-enter it synchronously.
            DispatchQueue.main.async {
                self?.handleNativeDockVisibilityChanged()
            }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        model.onMinimizedWindowsChanged = { [weak self] in self?.refreshAll() }
        model.onRunningAppsChanged = { [weak self] in self?.refreshAll() }
        nativePrefs = NativeDockPrefsReader.read()
        lastAccessibilityTrusted = AccessibilityPermission.isTrusted()
        nativeDockMonitor.update(
            prefs: nativePrefs,
            suppressed: model.deepHideApplied
        )
        fullscreenMonitor.start()
        refreshAll()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollNativeDock()
        }
        RunLoop.main.add(timer, forMode: .common)
        prefsTimer = timer
    }

    func stop() {
        fullscreenMonitor.stop()
        nativeDockMonitor.stop()
        prefsTimer?.invalidate()
        prefsTimer = nil
        windowAvoidance.shutdown()
        for instance in instances.values { instance.destroy() }
        instances.removeAll()
        started = false
    }

    var hasExpandedDock: Bool {
        instances.values.contains { $0.isExpanded }
    }

    func refreshNow() {
        fullscreenMonitor.refresh()
        refreshAll()
    }

    /// Polls the native Dock preferences and screen geometry once per second.
    /// Resizing the native Dock (dragging its separator), moving it to another edge, or changing
    /// its magnification settings updates `visibleFrame` / prefs; our strip and panel must move
    /// away by the same distance so they never intrude on the native Dock band.
    private func pollNativeDock() {
        let prefs = NativeDockPrefsReader.read()
        let prefsChanged = prefs != nativePrefs
        if prefsChanged {
            nativePrefs = prefs
            logger.log("native_dock_prefs_changed", [
                "role": "launcher",
                "autohide": prefs.autohide,
                "orientation": prefs.orientation.rawValue,
                "tilesize": Double(prefs.tilesize),
                "magnification": prefs.magnification,
                "largesize": Double(prefs.largesize)
            ])
        }
        let displaysChanged = model.refreshDisplays()
        if displaysChanged {
            logger.log("displays_refreshed", [
                "role": "launcher",
                "displays": model.displays.map { screen -> [String: Any] in
                    [
                        "uuid": screen.uuid,
                        "frame_appkit": rectArray(screen.frame),
                        "visible_frame_appkit": rectArray(screen.visibleFrame)
                    ]
                }
            ])
        }
        let trustedNow = AccessibilityPermission.isTrusted()
        let trustChanged = trustedNow != lastAccessibilityTrusted
        if trustChanged {
            lastAccessibilityTrusted = trustedNow
            model.refreshAccessibility()
            logger.log("accessibility_poll_changed", ["role": "launcher", "trusted": trustedNow])
        }
        if prefsChanged || displaysChanged || trustChanged {
            refreshAll()
        }
    }

    private func handleNativeDockVisibilityChanged() {
        guard started else { return }
        logger.log("native_dock_visibility_changed", [
            "role": "launcher",
            "revealed": nativeDockMonitor.revealed,
            "autohide": nativePrefs.autohide,
            "orientation": nativePrefs.orientation.rawValue
        ])
        refreshAll()
    }

    private func handleFullscreenChange(_ set: Set<String>) {
        let old = fullscreenUUIDs
        fullscreenUUIDs = set
        if old != set {
            logger.log("fullscreen_state_changed", [
                "role": "launcher",
                "fullscreen_displays": Array(set).sorted()
            ])
        }
        // Fullscreen transitions can change visibleFrame/menu-bar insets; re-read before layout.
        _ = model.refreshDisplays()
        refreshAll()
    }

    /// Docks that stay visible over full-screen Spaces (`alwaysPinned`, or `auto` with this
    /// dock's `hideInFullscreen` off) keep spanning every Space. The other docks are bound to
    /// the active Space so a desktop strip never rides along into a full-screen Space while the
    /// switch is in flight; their `orderFrontRegardless()` calls move them where they belong.
    private func spansAllSpaces(dock: DockConfig?) -> Bool {
        switch model.config.settings.fullscreenMode {
        case .alwaysPinned:
            return true
        case .edgeOnly:
            return false
        case .auto:
            return !(dock?.behavior.hideInFullscreen ?? true)
        }
    }

    private func effectiveFullscreen(for displayUUID: String, dock: DockConfig?) -> Bool {
        guard !spansAllSpaces(dock: dock) else { return false }
        switch model.config.settings.fullscreenMode {
        case .alwaysPinned:
            return false
        case .edgeOnly:
            return true
        case .auto:
            return fullscreenUUIDs.contains(displayUUID)
        }
    }

    /// Runs after a Space-change scan settles (including desktop-to-desktop switches where the
    /// full-screen set did not change): collapse transient surfaces and move resting visible
    /// panels onto the newly active Space.
    private func handleSpaceSettled() {
        guard started else { return }
        for instance in instances.values {
            instance.spaceDidSettle()
        }
    }

    func refreshAll() {
        let deepHide = model.deepHideApplied
        let nativeDockSuppressed = deepHide
            || !model.config.settings.docksVisible
        nativeDockMonitor.update(prefs: nativePrefs, suppressed: nativeDockSuppressed)
        guard model.config.settings.docksVisible else {
            for instance in instances.values { instance.destroy() }
            instances.removeAll()
            updateWindowAvoidance(bandsByDisplay: [:])
            return
        }

        // Duplicate UUIDs can appear (mirroring or byte-identical EDID); keep the first display instead of trapping.
        let displaysByUUID = Dictionary(model.displays.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var desiredKeys = Set<String>()
        var bandsByDisplay: [String: [ReservedBand]] = [:]

        for (displayUUID, profile) in model.config.displays {
            guard let screen = displaysByUUID[displayUUID] else { continue }
            let footprint = nativeDockSuppressed
                ? nil
                : NativeDockCalculator.footprint(
                    for: screen,
                    prefs: nativePrefs,
                    autohideRevealed: nativeDockMonitor.revealed
                )
            // A genuine fullscreen Space or a deep-hidden system Dock leaves no native band;
            // ignore any stale Dock inset in visibleFrame so the dock sits flush with the edge.
            let nativeDockHidden = fullscreenUUIDs.contains(displayUUID)
            let ignoresNativeDockBand = NativeDockBandPolicy.ignoresNativeDockBand(
                fullscreen: nativeDockHidden,
                deepHide: deepHide
            )
            var seenEdges = Set<Edge>()
            for dock in profile.docks where !seenEdges.contains(dock.edge) {
                seenEdges.insert(dock.edge)
                let key = "\(displayUUID)|\(dock.id.uuidString)"
                let mirroredWindowCount = dock.behavior.showMinimizedWindows ? model.minimizedWindows.count : 0
                let transientAppCount = model.transientRunningApps(for: dock).count
                let layout = DockLayoutCalculator.layout(
                    screen: screen,
                    dock: dock,
                    nativeFootprint: footprint,
                    nativeDockHidden: ignoresNativeDockBand,
                    mirroredWindowCount: mirroredWindowCount,
                    transientAppCount: transientAppCount
                )
                // Reserving desktop space for other apps only applies on the desktop Space, and an
                // auto-hiding LaunchDock should float over windows (like an auto-hidden native Dock)
                // instead of permanently shrinking their workspace.
                if NativeDockBandPolicy.reservesOwnBand(fullscreen: nativeDockHidden, autoHide: dock.behavior.autoHide) {
                    bandsByDisplay[displayUUID, default: []].append(
                        SpaceReservationBuilder.band(edge: dock.edge, layout: layout)
                    )
                }
                let fullscreen = effectiveFullscreen(for: displayUUID, dock: dock)
                let spansAll = spansAllSpaces(dock: dock)
                desiredKeys.insert(key)

                let magnificationHeadroom = DockMagnification.stageHeadroom(
                    for: dock,
                    mirroredWindowCount: mirroredWindowCount,
                    transientAppCount: transientAppCount
                )
                if let existing = instances[key], existing.edge == dock.edge, existing.screen.uuid == screen.uuid {
                    existing.update(
                        layout: layout,
                        behavior: dock.behavior,
                        magnificationHeadroom: magnificationHeadroom
                    )
                    existing.setSpansAllSpaces(spansAll)
                    existing.setFullscreen(fullscreen)
                } else {
                    if let existing = instances[key] {
                        existing.destroy()
                        instances.removeValue(forKey: key)
                    }
                    let instance = DockInstance(
                        model: model,
                        logger: logger,
                        displayUUID: displayUUID,
                        dockID: dock.id,
                        edge: dock.edge,
                        screen: screen,
                        layout: layout,
                        behavior: dock.behavior,
                        magnificationHeadroom: magnificationHeadroom,
                        spansAllSpaces: spansAll,
                        startsFullscreen: fullscreen,
                        coordinator: self
                    )
                    instances[key] = instance
                    var fields: [String: Any] = [
                        "role": "launcher",
                        "dock_id": dock.id.uuidString,
                        "display_uuid": displayUUID,
                        "edge": dock.edge.rawValue,
                        "fullscreen": fullscreen,
                        "trigger_frame_appkit": rectArray(layout.triggerFrame),
                        "strip_frame_appkit": rectArray(layout.stripFrame),
                        "panel_frame_appkit": rectArray(layout.panelFrame),
                        "work_frame_appkit": rectArray(layout.workFrame),
                        "edge_offset": Double(layout.edgeOffset),
                        "reserved_native_thickness": Double(layout.reservedNativeThickness),
                        "native_dock_revealed": nativeDockMonitor.revealed,
                        "top_inset": Double(layout.topInset)
                    ]
                    if let footprint {
                        fields["native_footprint"] = [
                            "edge": footprint.edge.rawValue,
                            "thickness": Double(footprint.thickness),
                            "estimated": footprint.estimated,
                            "measured_visible": footprint.measuredVisible
                        ]
                    }
                    logger.log("dock_created", fields)
                }
            }
        }

        for (key, instance) in instances where !desiredKeys.contains(key) {
            instance.destroy()
            instances.removeValue(forKey: key)
        }
        updateWindowAvoidance(bandsByDisplay: bandsByDisplay)
    }

    private func updateWindowAvoidance(bandsByDisplay: [String: [ReservedBand]]) {
        let trusted = AccessibilityPermission.isTrusted()
        let enabled = model.config.settings.windowAvoidanceEnabled && model.config.settings.docksVisible
        windowAvoidance.update(
            screens: model.displays,
            bandsByDisplay: bandsByDisplay,
            fullscreenDisplays: fullscreenUUIDs,
            enabled: enabled,
            trusted: trusted
        )
    }

    func handleHotkey() {
        if let expanded = instances.values.first(where: { $0.isExpanded }) {
            expanded.handleHotkey()
            return
        }
        let mouse = NSEvent.mouseLocation
        let targetDisplay = model.displays.first(where: { $0.frame.contains(mouse) }) ?? model.displays.first
        guard let display = targetDisplay else { return }
        let candidates = instances.values.filter { $0.displayUUID == display.uuid }
        guard !candidates.isEmpty else {
            logger.log("hotkey_no_dock_on_display", ["role": "launcher", "display_uuid": display.uuid])
            return
        }
        let order = Dictionary(uniqueKeysWithValues: Edge.allCases.enumerated().map { ($1, $0) })
        let sorted = candidates.sorted { (order[$0.edge] ?? 0) < (order[$1.edge] ?? 0) }
        let target = sorted.first(where: { dockHasLauncher($0, displayUUID: display.uuid) }) ?? sorted[0]
        logger.log("hotkey_dispatch", [
            "role": "launcher",
            "display_uuid": display.uuid,
            "dock_id": target.dockID.uuidString
        ])
        target.handleHotkey()
    }

    private func dockHasLauncher(_ instance: DockInstance, displayUUID: String) -> Bool {
        model.config.displays[displayUUID]?.docks
            .first(where: { $0.id == instance.dockID })?
            .pinned.contains(.launcher) ?? false
    }

    func dockDidExpand(_ dock: DockInstance) {
        for other in instances.values where other !== dock {
            other.dispatch(.otherDockExpanded)
        }
    }
}
