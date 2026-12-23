import Foundation
import AppKit
import SwiftUI
import LaunchDockCore

// MARK: - Panel & tracking views

final class DockHostPanel: NSPanel {
    let allowsKey: Bool

    init(frame: NSRect, level: NSWindow.Level, label: String, allowsKey: Bool) {
        self.allowsKey = allowsKey
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = label
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = !allowsKey
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .none
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Set level last: isFloatingPanel resets it to .floating.
        self.level = level
        self.setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

final class TriggerTrackingView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

final class HoverTrackingContainer: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    init(frame: NSRect, hostingView: NSView) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

// MARK: - Dock instance

final class DockInstance {
    let displayUUID: String
    let dockID: UUID
    let edge: Edge
    let screen: ScreenGeometry
    let model: AppModel
    let logger: AppLogger
    weak var coordinator: DockCoordinator?

    private(set) var layout: DockLayout
    private(set) var behavior: DockBehavior
    private(set) var phase: DockPhase
    private var stateMachine: DockStateMachine

    private var triggerPanel: DockHostPanel!
    private var stripPanel: DockHostPanel!
    private var expandedPanel: DockHostPanel!
    private var triggerView: TriggerTrackingView!
    private var stripContainer: HoverTrackingContainer?

    private var revealWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var destroyed = false

    var isExpanded: Bool { phase == .expanded }

    private var baseLogFields: [String: Any] {
        [
            "role": "launcher",
            "dock_id": dockID.uuidString,
            "display_uuid": displayUUID,
            "edge": edge.rawValue
        ]
    }

    init(
        model: AppModel,
        logger: AppLogger,
        displayUUID: String,
        dockID: UUID,
        edge: Edge,
        screen: ScreenGeometry,
        layout: DockLayout,
        behavior: DockBehavior,
        startsFullscreen: Bool,
        coordinator: DockCoordinator
    ) {
        self.model = model
        self.logger = logger
        self.displayUUID = displayUUID
        self.dockID = dockID
        self.edge = edge
        self.screen = screen
        self.layout = layout
        self.behavior = behavior
        self.coordinator = coordinator
        self.stateMachine = DockStateMachine(startsFullscreen: startsFullscreen)
        self.phase = stateMachine.phase
        setupPanels()
        applyInitialPhase()
    }

    // MARK: Setup

    private func setupPanels() {
        let statusBar = Int(NSWindow.Level.statusBar.rawValue)
        let triggerLevel = NSWindow.Level(rawValue: statusBar + 1)
        let stripLevel = NSWindow.Level(rawValue: statusBar + 2)
        let panelLevel = NSWindow.Level(rawValue: statusBar + 3)

        // Trigger (4pt invisible strip at the physical screen edge)
        triggerPanel = DockHostPanel(frame: layout.triggerFrame, level: triggerLevel, label: "LaunchDockTrigger", allowsKey: false)
        triggerView = TriggerTrackingView(frame: NSRect(origin: .zero, size: layout.triggerFrame.size))
        triggerView.autoresizingMask = [.width, .height]
        triggerView.wantsLayer = true
        triggerView.layer?.backgroundColor = NSColor(white: 0, alpha: 0.01).cgColor
        triggerView.onEnter = { [weak self] in
            self?.dispatch(.edgeEntered, sourceEvent: "trigger_enter")
        }
        triggerView.onExit = { [weak self] in
            self?.dispatch(.edgeExited, sourceEvent: "trigger_exit")
        }
        triggerPanel.contentView = triggerView

        // Strip (collapsed dock)
        stripPanel = DockHostPanel(frame: layout.stripFrame, level: stripLevel, label: "LaunchDockStrip", allowsKey: false)
        let stripRoot = DockStripView(
            model: model,
            displayUUID: displayUUID,
            dockID: dockID,
            onLauncher: { [weak self] in self?.launcherClicked() },
            onAppTap: { [weak self] appID in self?.model.handleDockIconTap(appID) },
            onFolderTap: { [weak self] folderID in self?.folderClicked(folderID) }
        )
        let stripHosting = NSHostingView(rootView: stripRoot)
        stripHosting.frame = NSRect(origin: .zero, size: layout.stripFrame.size)
        stripHosting.autoresizingMask = [.width, .height]
        stripHosting.wantsLayer = true
        stripHosting.layer?.backgroundColor = NSColor.clear.cgColor
        let container = HoverTrackingContainer(frame: NSRect(origin: .zero, size: layout.stripFrame.size), hostingView: stripHosting)
        container.onEnter = { [weak self] in
            self?.dispatch(.stripEntered, sourceEvent: "strip_enter")
        }
        container.onExit = { [weak self] in
            self?.dispatch(.stripExited, sourceEvent: "strip_exit")
        }
        stripPanel.contentView = container
        stripContainer = container

        // Expanded Launchpad panel (key-capable non-activating panel for search input)
        expandedPanel = DockHostPanel(frame: layout.panelFrame, level: panelLevel, label: "LaunchDockExpanded", allowsKey: true)
        let panelRoot = LaunchpadPanelView(
            model: model,
            displayUUID: displayUUID,
            dockID: dockID,
            onDismiss: { [weak self] in self?.dispatch(.dismiss, sourceEvent: "dismiss_requested") }
        )
        let panelHosting = NSHostingView(rootView: panelRoot)
        panelHosting.frame = NSRect(origin: .zero, size: layout.panelFrame.size)
        panelHosting.autoresizingMask = [.width, .height]
        panelHosting.wantsLayer = true
        panelHosting.layer?.backgroundColor = NSColor.clear.cgColor
        expandedPanel.contentView = panelHosting
    }

    private func applyInitialPhase() {
        let fields = baseLogFields.merging([
            "state": phase.rawValue,
            "screen_frame_appkit": rectArray(screen.frame),
            "screen_visible_frame_appkit": rectArray(screen.visibleFrame),
            "screen_top_inset": Double(screen.topInset),
            "trigger_frame_appkit": rectArray(layout.triggerFrame),
            "strip_frame_appkit": rectArray(layout.stripFrame),
            "panel_frame_appkit": rectArray(layout.panelFrame),
            "work_frame_appkit": rectArray(layout.workFrame),
            "edge_offset": Double(layout.edgeOffset),
            "reserved_native_thickness": Double(layout.reservedNativeThickness),
            "panel_border_levels": [
                "trigger": Int(triggerPanel.level.rawValue),
                "strip": Int(stripPanel.level.rawValue),
                "panel": Int(expandedPanel.level.rawValue)
            ],
            "server_ax_trusted_for_prototype": AccessibilityPermission.isTrusted(),
            "frontmost": frontmostAppInfo()
        ]) { _, new in new }
        logger.log("dock_ready", fields)

        if phase == .fullscreenHidden {
            triggerPanel.setFrame(layout.triggerFrame, display: true)
            triggerPanel.orderFrontRegardless()
        } else {
            stripPanel.setFrame(layout.stripFrame, display: true)
            stripPanel.orderFrontRegardless()
        }
    }

    // MARK: Public coordinator hooks

    func update(layout newLayout: DockLayout, behavior newBehavior: DockBehavior) {
        guard !destroyed else { return }
        let changed = newLayout != layout
        layout = newLayout
        behavior = newBehavior
        guard changed else { return }
        triggerPanel.setFrame(newLayout.triggerFrame, display: true)
        stripPanel.setFrame(newLayout.stripFrame, display: true)
        expandedPanel.setFrame(newLayout.panelFrame, display: true)
        logger.log("layout_updated", baseLogFields.merging([
            "state": phase.rawValue,
            "trigger_frame_appkit": rectArray(newLayout.triggerFrame),
            "strip_frame_appkit": rectArray(newLayout.stripFrame),
            "panel_frame_appkit": rectArray(newLayout.panelFrame),
            "work_frame_appkit": rectArray(newLayout.workFrame),
            "edge_offset": Double(newLayout.edgeOffset),
            "reserved_native_thickness": Double(newLayout.reservedNativeThickness)
        ]) { _, new in new })
    }

    func setFullscreen(_ isFullscreen: Bool) {
        dispatch(.fullscreenChanged(isFullscreen), sourceEvent: "fullscreen_changed")
    }

    func handleHotkey() {
        dispatch(.hotkeyPressed, sourceEvent: "hotkey")
    }

    func dispatch(_ event: DockEvent, sourceEvent: String? = nil) {
        guard !destroyed else { return }
        let oldPhase = phase
        let effects = stateMachine.handle(event, revealDelay: behavior.revealDelay, hideDelay: behavior.hideDelay)
        phase = stateMachine.phase
        if let sourceEvent {
            logInput(sourceEvent, event: event, oldPhase: oldPhase)
        }
        if phase != oldPhase {
            logger.log("state_changed", baseLogFields.merging([
                "from": oldPhase.rawValue,
                "to": phase.rawValue,
                "frontmost": frontmostAppInfo()
            ]) { _, new in new })
        }
        apply(effects)
    }

    func destroy() {
        guard !destroyed else { return }
        destroyed = true
        revealWork?.cancel()
        hideWork?.cancel()
        removePanelMonitors()
        triggerPanel.orderOut(nil)
        stripPanel.orderOut(nil)
        expandedPanel.orderOut(nil)
        logger.log("dock_destroyed", baseLogFields.merging(["state": phase.rawValue]) { _, new in new })
    }

    private func launcherClicked() {
        dispatch(.stripClicked, sourceEvent: "strip_clicked")
    }

    private func folderClicked(_ folderID: UUID) {
        model.requestOpenFolder(folderID)
        dispatch(.stripClicked, sourceEvent: "strip_clicked_folder")
    }

    // MARK: Effects

    private func apply(_ effects: [DockEffect]) {
        for effect in effects {
            switch effect {
            case .scheduleReveal(let delay):
                revealWork?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.dispatch(.revealTimeout) }
                revealWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

            case .cancelReveal:
                revealWork?.cancel()
                revealWork = nil

            case .scheduleHide(let delay):
                hideWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !self.destroyed else { return }
                    let inside = self.pointerInsideEdgeTargets()
                    self.dispatch(.hideTimeout(pointerInside: inside), sourceEvent: "hide_timeout")
                }
                hideWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

            case .cancelHide:
                hideWork?.cancel()
                hideWork = nil

            case .showTrigger:
                triggerPanel.setFrame(layout.triggerFrame, display: true)
                triggerPanel.orderFrontRegardless()

            case .hideTrigger:
                triggerPanel.orderOut(nil)

            case .showStrip:
                stripPanel.setFrame(layout.stripFrame, display: true)
                stripPanel.orderFrontRegardless()
                logger.log("strip_shown", baseLogFields.merging([
                    "state": phase.rawValue,
                    "trigger_visible": triggerPanel.isVisible,
                    "strip_visible": stripPanel.isVisible,
                    "panel_visible": expandedPanel.isVisible,
                    "frontmost": frontmostAppInfo(),
                    "pointer_cg": pointerCGArray(),
                    "windows": windowSnapshot()
                ]) { _, new in new })

            case .hideStrip:
                let wasVisible = stripPanel.isVisible
                stripPanel.orderOut(nil)
                if wasVisible {
                    logger.log("strip_hidden", baseLogFields.merging([
                        "state": phase.rawValue,
                        "trigger_visible": triggerPanel.isVisible,
                        "strip_visible": stripPanel.isVisible,
                        "frontmost": frontmostAppInfo(),
                        "pointer_cg": pointerCGArray()
                    ]) { _, new in new })
                }

            case .showPanel(let focusSearch):
                expandedPanel.setFrame(layout.panelFrame, display: true)
                expandedPanel.orderFrontRegardless()
                expandedPanel.makeKey()
                installPanelMonitors()
                if focusSearch {
                    model.requestSearchFocus()
                }
                logger.log("panel_expanded", baseLogFields.merging([
                    "state": phase.rawValue,
                    "panel_visible": expandedPanel.isVisible,
                    "panel_is_key_window": expandedPanel.isKeyWindow,
                    "app_is_active": NSApp.isActive,
                    "trigger_visible": triggerPanel.isVisible,
                    "strip_visible": stripPanel.isVisible,
                    "panel_frame_appkit": rectArray(layout.panelFrame),
                    "work_frame_appkit": rectArray(layout.workFrame),
                    "frontmost": frontmostAppInfo(),
                    "pointer_cg": pointerCGArray(),
                    "windows": windowSnapshot()
                ]) { _, new in new })
                scheduleKeyStateLog()
                coordinator?.dockDidExpand(self)

            case .hidePanel:
                let wasVisible = expandedPanel.isVisible
                removePanelMonitors()
                expandedPanel.orderOut(nil)
                if wasVisible {
                    logger.log("panel_dismissed", baseLogFields.merging([
                        "state": phase.rawValue,
                        "panel_visible": expandedPanel.isVisible,
                        "trigger_visible": triggerPanel.isVisible,
                        "strip_visible": stripPanel.isVisible,
                        "frontmost": frontmostAppInfo(),
                        "app_is_active": NSApp.isActive
                    ]) { _, new in new })
                }
            }
        }
    }

    private func scheduleKeyStateLog() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, !self.destroyed, self.phase == .expanded else { return }
            self.logger.log("panel_key_state", self.baseLogFields.merging([
                "state": self.phase.rawValue,
                "panel_visible": self.expandedPanel.isVisible,
                "panel_is_key_window": self.expandedPanel.isKeyWindow,
                "panel_can_become_key": self.expandedPanel.canBecomeKey,
                "app_is_active": NSApp.isActive,
                "frontmost": frontmostAppInfo()
            ]) { _, new in new })
        }
    }

    // MARK: Panel monitors

    private func installPanelMonitors() {
        removePanelMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dispatch(.dismiss, sourceEvent: "outside_click_global")
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.expandedPanel {
                self.dispatch(.dismiss, sourceEvent: "outside_click_local")
            }
            return event
        }
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.keyCode == 53, self.phase == .expanded else { return event }
            self.dispatch(.dismiss, sourceEvent: "escape")
            return nil
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.phase == .expanded else { return }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() {
                self.dispatch(.dismiss, sourceEvent: "app_activated")
            }
        }
    }

    private func removePanelMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let escapeKeyMonitor {
            NSEvent.removeMonitor(escapeKeyMonitor)
            self.escapeKeyMonitor = nil
        }
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    // MARK: Logging helpers

    private func logInput(_ sourceEvent: String, event: DockEvent, oldPhase: DockPhase) {
        var fields = baseLogFields
        fields["state_before"] = oldPhase.rawValue
        fields["state"] = phase.rawValue
        fields["frontmost"] = frontmostAppInfo()
        fields["pointer_cg"] = pointerCGArray()
        switch event {
        case .hideTimeout(let inside):
            fields["pointer_inside"] = inside
        default:
            break
        }
        logger.log(sourceEvent, fields)
    }

    private func pointerInsideEdgeTargets() -> Bool {
        let pointer = NSEvent.mouseLocation
        return layout.stripFrame.contains(pointer) || layout.triggerFrame.contains(pointer)
    }

    private func pointerCGArray() -> [Double] {
        let pointer = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return [Double(pointer.x), Double(primaryHeight - pointer.y)]
    }

    private func windowSnapshot() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var result: [[String: Any]] = []
        for item in raw.prefix(12) {
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -999
            let number = (item[kCGWindowNumber as String] as? NSNumber)?.intValue ?? -1
            let onscreen = (item[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
            let bounds = item[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let x = (bounds["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (bounds["Y"] as? NSNumber)?.doubleValue ?? 0
            let width = (bounds["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
            result.append([
                "owner": owner,
                "layer": layer,
                "number": number,
                "onscreen": onscreen,
                "bounds_cg": [x, y, width, height]
            ])
        }
        return result
    }
}
