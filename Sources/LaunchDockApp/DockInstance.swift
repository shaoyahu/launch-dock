import Foundation
import AppKit
import QuartzCore
import SwiftUI
import LaunchDockCore

// MARK: - Panel & tracking views

extension NSWindow.CollectionBehavior {
    /// Visible dock surfaces follow the active Space instead of joining every Space, so a strip
    /// visible on a desktop never rides along into a full-screen Space while a Space switch is
    /// in flight. `orderFrontRegardless()` moves a panel onto the active Space when it is shown
    /// (desktop re-assert, full-screen edge reveal). Docks pinned in full screen keep the old
    /// every-Space behavior; the invisible trigger always uses it to catch edge hover everywhere.
    static func dockSurface(spansAllSpaces: Bool) -> NSWindow.CollectionBehavior {
        spansAllSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.moveToActiveSpace, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
}

final class DockHostPanel: NSPanel {
    let allowsKey: Bool

    init(frame: NSRect, level: NSWindow.Level, label: String, allowsKey: Bool, spansAllSpaces: Bool = false) {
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
        self.collectionBehavior = .dockSurface(spansAllSpaces: spansAllSpaces)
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
    private var spansAllSpaces: Bool
    private var stateMachine: DockStateMachine

    private var triggerPanel: DockHostPanel!
    private var stripPanel: DockHostPanel!
    private var magnifyOverlayPanel: DockHostPanel!
    private var magnifyOverlayView: MagnifyOverlayView!
    private var expandedPanel: DockHostPanel!
    private var hoverLabelPanel: HoverLabelPanel!
    private var triggerView: TriggerTrackingView!
    private var stripContainer: HoverTrackingContainer?
    private let magnify = StripMagnificationModel()
    private let stripTapFeedback = StripTapFeedbackModel()
    private var magnificationHeadroom: CGFloat

    private var revealWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var menuObservers: [NSObjectProtocol] = []
    private var stripInteractionActive = false
    private var menuTrackingActive = false
    /// A trigger ordered in under a stationary pointer must not treat that stale hover as an
    /// intentional edge entry (e.g. entering full screen while the pointer still rests at the
    /// bottom strip): wait until the pointer leaves the trigger before revealing again.
    private var edgeTriggerGate = EdgeTriggerGate()
    private var destroyed = false

    // Presence animation state for the SwiftUI content of the strip and expanded panel.
    private let stripPresentation = PanelPresentation()
    private let panelPresentation = PanelPresentation()
    private var stripShowWork: DispatchWorkItem?
    private var panelShowWork: DispatchWorkItem?
    private var stripHideWork: DispatchWorkItem?
    private var panelHideWork: DispatchWorkItem?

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
        magnificationHeadroom: CGFloat,
        spansAllSpaces: Bool,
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
        self.spansAllSpaces = spansAllSpaces
        self.magnificationHeadroom = max(0, magnificationHeadroom)
        self.coordinator = coordinator
        self.stateMachine = DockStateMachine(startsFullscreen: startsFullscreen, autoHide: behavior.autoHide)
        self.phase = stateMachine.phase
        setupPanels()
        observeContextMenuTracking()
        applyInitialPhase()
    }

    /// A right-click context menu is tracked by AppKit in its own modal run loop; keep an
    /// edge-revealed strip alive while its menu is open even if the pointer moves into the menu.
    private func observeContextMenuTracking() {
        let center = NotificationCenter.default
        menuObservers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, !self.destroyed else { return }
            self.menuTrackingActive = true
            if self.phase == .revealed {
                self.dispatch(.stripEntered, sourceEvent: "menu_tracking_begin")
            }
        })
        menuObservers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, !self.destroyed else { return }
            self.menuTrackingActive = false
            if self.phase == .revealed {
                self.dispatch(.stripExited, sourceEvent: "menu_tracking_end")
            }
        })
    }

    /// Called by the strip while a pinned item is being dragged so a fullscreen-revealed strip
    /// does not auto-hide mid-drag when the pointer leaves its bounds.
    func setStripInteraction(_ active: Bool) {
        guard !destroyed, stripInteractionActive != active else { return }
        stripInteractionActive = active
        guard phase == .revealed else { return }
        if active {
            dispatch(.stripEntered, sourceEvent: "strip_interaction_begin")
        } else {
            dispatch(.stripExited, sourceEvent: "strip_interaction_end")
        }
    }

    // MARK: Setup

    private func setupPanels() {
        let statusBar = Int(NSWindow.Level.statusBar.rawValue)
        let triggerLevel = NSWindow.Level(rawValue: statusBar + 1)
        let stripLevel = NSWindow.Level(rawValue: statusBar + 2)
        let overlayLevel = NSWindow.Level(rawValue: statusBar + 3)
        let panelLevel = NSWindow.Level(rawValue: statusBar + 4)

        // Trigger (4pt invisible strip at the physical screen edge). It spans every Space
        // (including full-screen Spaces) so edge hover can reveal the strip anywhere.
        triggerPanel = DockHostPanel(frame: layout.triggerFrame, level: triggerLevel, label: "LaunchDockTrigger", allowsKey: false, spansAllSpaces: true)
        triggerView = TriggerTrackingView(frame: NSRect(origin: .zero, size: layout.triggerFrame.size))
        triggerView.autoresizingMask = [.width, .height]
        triggerView.wantsLayer = true
        triggerView.layer?.backgroundColor = NSColor(white: 0, alpha: 0.01).cgColor
        triggerView.onEnter = { [weak self] in
            guard let self, self.edgeTriggerGate.allowsEntry else { return }
            self.dispatch(.edgeEntered, sourceEvent: "trigger_enter")
        }
        triggerView.onExit = { [weak self] in
            guard let self else { return }
            if self.edgeTriggerGate.isSuppressed {
                self.edgeTriggerGate.pointerExited()
                self.logger.log("trigger_reveal_rearmed", self.baseLogFields)
            }
            self.dispatch(.edgeExited, sourceEvent: "trigger_exit")
        }
        triggerPanel.contentView = triggerView

        // Strip (collapsed dock)
        stripPanel = DockHostPanel(frame: layout.stripFrame, level: stripLevel, label: "LaunchDockStrip", allowsKey: false, spansAllSpaces: spansAllSpaces)
        let stripRoot = DockStripView(
            model: model,
            displayUUID: displayUUID,
            dockID: dockID,
            presentation: stripPresentation,
            magnify: magnify,
            hits: magnify.hits,
            tapFeedback: stripTapFeedback,
            onLauncher: { [weak self] in self?.launcherClicked() },
            onAppTap: { [weak self] appID in self?.model.handleDockIconTap(appID) },
            onFolderTap: { [weak self] folderID in self?.folderClicked(folderID) },
            onMinimizedWindowTap: { [weak self] entry in self?.model.restoreMinimizedWindow(entry) },
            onStripInteraction: { [weak self] active in self?.setStripInteraction(active) },
            onHoverName: { [weak self] info in self?.updateHoverLabel(info) }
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
        expandedPanel = DockHostPanel(frame: layout.panelFrame, level: panelLevel, label: "LaunchDockExpanded", allowsKey: true, spansAllSpaces: spansAllSpaces)
        let panelRoot = LaunchpadPanelView(
            model: model,
            displayUUID: displayUUID,
            dockID: dockID,
            presentation: panelPresentation,
            onDismiss: { [weak self] in self?.dispatch(.dismiss, sourceEvent: "dismiss_requested") }
        )
        let panelHosting = NSHostingView(rootView: panelRoot)
        panelHosting.frame = NSRect(origin: .zero, size: layout.panelFrame.size)
        panelHosting.autoresizingMask = [.width, .height]
        panelHosting.wantsLayer = true
        panelHosting.layer?.backgroundColor = NSColor.clear.cgColor
        expandedPanel.contentView = panelHosting

        // Pointer-magnification overlay: a click-through stage window above the strip but below
        // the expanded panel. It hosts one small NSHostingView per cell inside an AppKit view
        // that moves cells with Core Animation layer transforms, so tracking the pointer never
        // triggers a SwiftUI layout pass or icon re-render.
        let initialOverlayFrame = stageFrame()
        magnifyOverlayPanel = DockHostPanel(
            frame: initialOverlayFrame,
            level: overlayLevel,
            label: "LaunchDockMagnifyOverlay",
            allowsKey: false,
            spansAllSpaces: spansAllSpaces
        )
        magnifyOverlayPanel.ignoresMouseEvents = true
        let overlayView = MagnifyOverlayView(
            model: model,
            displayUUID: displayUUID,
            dockID: dockID,
            tapFeedback: stripTapFeedback
        )
        overlayView.frame = NSRect(origin: .zero, size: initialOverlayFrame.size)
        overlayView.autoresizingMask = [.width, .height]
        magnifyOverlayPanel.contentView = overlayView
        magnifyOverlayView = overlayView
        magnifyOverlayPanel.orderOut(nil)

        // Hover name bubble (system-Dock style tooltip) above every other dock surface.
        hoverLabelPanel = HoverLabelPanel(level: NSWindow.Level(rawValue: panelLevel.rawValue + 1))
        hoverLabelPanel.setSpansAllSpaces(spansAllSpaces)

        magnify.onActiveChange = { [weak self] active in
            self?.handleMagnifyActive(active)
        }
        magnify.onOverlayLayout = { [weak self] layout, origin, animated, duration in
            self?.magnifyOverlayView?.apply(
                layout: layout,
                contentOrigin: origin,
                animated: animated,
                duration: duration
            )
        }
        syncMagnifyOverlay(resetIfChanged: false)
    }

    private var currentDock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    /// Rebuilds/relayouts the AppKit magnification overlay and feeds the same cell geometry to
    /// the magnification model (hit targets and overlay share one layout computation).
    private func syncMagnifyOverlay(resetIfChanged: Bool) {
        guard let dock = currentDock, let overlay = magnifyOverlayView else { return }
        let transient = model.transientRunningApps(for: dock)
        let mirrored = dock.behavior.showMinimizedWindows ? model.minimizedWindows : []
        let rebuilt = overlay.rebuild(
            edge: dock.edge,
            pillSize: layout.stripFrame.size,
            headroom: magnificationHeadroom,
            spacing: CGFloat(dock.appearance.spacing),
            dock: dock,
            transient: transient,
            mirrored: mirrored
        )
        let cells = DockMagnification.cells(
            for: dock,
            mirroredWindowCount: mirrored.count,
            transientAppCount: transient.count
        )
        magnify.configure(
            cells: cells,
            spacing: CGFloat(dock.appearance.spacing),
            iconSize: CGFloat(dock.appearance.iconSize),
            strength: dock.appearance.magnification
        )
        if rebuilt && resetIfChanged {
            resetMagnification()
        }
    }

    private func stageFrame() -> CGRect {
        DockMagnification.stageFrame(stripFrame: layout.stripFrame, edge: edge, headroom: magnificationHeadroom)
    }

    /// Shows or hides the click-through magnification overlay. Expansion only applies to the
    /// overlay window; the interactive strip panel stays at the pill's base frame so it never
    /// intercepts clicks outside the pill.
    private func handleMagnifyActive(_ active: Bool) {
        guard !destroyed, let magnifyOverlayPanel else { return }
        if active {
            guard phase != .expanded, stripPanel.isVisible else {
                magnify.reset()
                return
            }
            let frame = stageFrame()
            magnifyOverlayPanel.setFrame(frame, display: true)
            magnifyOverlayView.frame = NSRect(origin: .zero, size: frame.size)
            magnifyOverlayPanel.orderFrontRegardless()
            logger.log("magnify_overlay_shown", baseLogFields.merging([
                "state": phase.rawValue,
                "overlay_frame_appkit": rectArray(frame),
                "magnify_headroom": Double(magnificationHeadroom)
            ]) { _, new in new })
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.magnify.isActive, !self.magnify.baseHidden else { return }
                self.magnifyOverlayPanel?.orderOut(nil)
                self.logger.log("magnify_overlay_hidden", self.baseLogFields.merging([
                    "state": self.phase.rawValue
                ]) { _, new in new })
            }
        }
    }

    private func resetMagnification() {
        magnify.reset()
        magnifyOverlayPanel?.orderOut(nil)
    }

    /// Shows, moves, or hides the hovered strip icon's name bubble. The anchor arrives in the
    /// strip's SwiftUI coordinates (top-left origin, y down) and is converted to screen
    /// AppKit coordinates (bottom-left origin) before placement.
    private func updateHoverLabel(_ info: StripHoverInfo?) {
        guard !destroyed, let hoverLabelPanel else { return }
        guard let info, stripPanel.isVisible, phase != .expanded else {
            hoverLabelPanel.orderOut(nil)
            return
        }
        let stripFrame = stripPanel.frame
        let iconFrame = CGRect(
            x: stripFrame.minX + info.anchor.minX,
            y: stripFrame.minY + (stripFrame.height - info.anchor.maxY),
            width: info.anchor.width,
            height: info.anchor.height
        )
        let size = HoverLabelPanel.size(for: info.name)
        let bubbleFrame = HoverLabelPlacement.frame(
            labelSize: size,
            iconFrame: iconFrame,
            screenFrame: screen.frame,
            edge: edge
        )
        hoverLabelPanel.present(info.name, frame: bubbleFrame)
    }

    private func hideHoverLabel() {
        hoverLabelPanel?.orderOut(nil)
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
                "magnify_overlay": Int(magnifyOverlayPanel.level.rawValue),
                "panel": Int(expandedPanel.level.rawValue)
            ],
            "magnify_headroom": Double(magnificationHeadroom),
            "server_ax_trusted_for_prototype": AccessibilityPermission.isTrusted(),
            "frontmost": frontmostAppInfo()
        ]) { _, new in new }
        logger.log("dock_ready", fields)

        if phase.isHidden {
            edgeTriggerGate.triggerShown(pointerInside: pointerInsideTrigger())
            triggerPanel.setFrame(layout.triggerFrame, display: true)
            triggerPanel.orderFrontRegardless()
        } else {
            stripPanel.setFrame(layout.stripFrame, display: true)
            stripPanel.orderFrontRegardless()
            stripPresentation.isShown = true
        }
    }

    // MARK: Public coordinator hooks

    func update(layout newLayout: DockLayout, behavior newBehavior: DockBehavior, magnificationHeadroom newHeadroom: CGFloat) {
        guard !destroyed else { return }
        let layoutChanged = newLayout != layout
        let headroom = max(0, newHeadroom)
        let headroomChanged = headroom != magnificationHeadroom
        let oldStripFrame = layout.stripFrame
        let autoHideChanged = newBehavior.autoHide != behavior.autoHide
        layout = newLayout
        behavior = newBehavior
        magnificationHeadroom = headroom
        if layoutChanged {
            hideHoverLabel()
            triggerPanel.setFrame(newLayout.triggerFrame, display: true)
            animateStripFrameIfNeeded(from: oldStripFrame, to: newLayout.stripFrame)
            expandedPanel.setFrame(newLayout.panelFrame, display: true)
            logger.log("layout_updated", baseLogFields.merging([
                "state": phase.rawValue,
                "trigger_frame_appkit": rectArray(newLayout.triggerFrame),
                "strip_frame_appkit": rectArray(newLayout.stripFrame),
                "panel_frame_appkit": rectArray(newLayout.panelFrame),
                "work_frame_appkit": rectArray(newLayout.workFrame),
                "edge_offset": Double(newLayout.edgeOffset),
                "reserved_native_thickness": Double(newLayout.reservedNativeThickness),
                "magnify_headroom": Double(magnificationHeadroom)
            ]) { _, new in new })
        }
        syncMagnifyOverlay(resetIfChanged: true)
        if (layoutChanged || headroomChanged) && magnify.isActive {
            if magnificationHeadroom <= 0 {
                resetMagnification()
            } else {
                magnifyOverlayPanel?.setFrame(stageFrame(), display: true)
            }
        }
        if autoHideChanged {
            let oldPhase = phase
            let effects = stateMachine.setAutoHide(newBehavior.autoHide)
            phase = stateMachine.phase
            if phase != oldPhase {
                logger.log("state_changed", baseLogFields.merging([
                    "from": oldPhase.rawValue,
                    "to": phase.rawValue,
                    "frontmost": frontmostAppInfo()
                ]) { _, new in new })
            }
            apply(effects)
        }
    }

    /// When pinned items change, the strip's content size changes; animate the panel frame so the
    /// glass pill grows/shrinks instead of snapping to the new length. Hidden strips and Reduce
    /// Motion keep the immediate frame assignment.
    private func animateStripFrameIfNeeded(from oldFrame: CGRect, to newFrame: CGRect) {
        guard oldFrame != newFrame,
              !phase.isHidden,
              stripPanel.isVisible,
              !reduceMotion else {
            stripPanel.setFrame(newFrame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = PanelMotion.stripResizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            stripPanel.animator().setFrame(newFrame, display: true)
        }, completionHandler: nil)
    }

    func setFullscreen(_ isFullscreen: Bool) {
        dispatch(.fullscreenChanged(isFullscreen), sourceEvent: "fullscreen_changed")
    }

    /// Updates whether the visible panels span every Space (dock pinned in full screen) or stay
    /// on the active Space (dock hidden in full screen), e.g. after toggling the mode in Settings.
    func setSpansAllSpaces(_ newValue: Bool) {
        guard !destroyed, spansAllSpaces != newValue else { return }
        spansAllSpaces = newValue
        let panelBehavior = NSWindow.CollectionBehavior.dockSurface(spansAllSpaces: newValue)
        stripPanel?.collectionBehavior = panelBehavior
        expandedPanel?.collectionBehavior = panelBehavior
        magnifyOverlayPanel?.collectionBehavior = panelBehavior
        hoverLabelPanel?.setSpansAllSpaces(newValue)
        if !phase.isHidden {
            reassertOnActiveSpace()
        }
    }

    /// Called after the active Space changed and full-screen state was refreshed. Transient
    /// surfaces (expanded panel, revealed strip) collapse; resting visible panels are moved
    /// onto the newly active Space. Hidden phases keep only the invisible all-Space trigger.
    func spaceDidSettle() {
        guard !destroyed else { return }
        resetMagnification()
        hideHoverLabel()
        dispatch(.spaceSwitched, sourceEvent: "space_switched")
        reassertOnActiveSpace()
        logger.log("space_settled", baseLogFields.merging([
            "state": phase.rawValue,
            "strip_visible": stripPanel.isVisible,
            "trigger_visible": triggerPanel.isVisible
        ]) { _, new in new })
    }

    /// Moves the visible panel for the current phase onto the active Space. Panels use
    /// `.moveToActiveSpace`, so `orderFrontRegardless()` is what carries them across a Space
    /// switch; a panel already on the active Space is unaffected.
    private func reassertOnActiveSpace() {
        switch phase {
        case .desktopPinned, .revealed:
            stripPanel.orderFrontRegardless()
        case .expanded:
            expandedPanel.orderFrontRegardless()
        case .desktopHidden, .fullscreenHidden:
            triggerPanel.orderFrontRegardless()
        }
    }

    func handleHotkey() {
        dispatch(.hotkeyPressed, sourceEvent: "hotkey")
    }

    func dispatch(_ event: DockEvent, sourceEvent: String? = nil) {
        guard !destroyed else { return }
        let oldPhase = phase
        let effects = stateMachine.handle(
            event,
            configuredRevealDelay: behavior.revealDelay,
            configuredHideDelay: behavior.hideDelay
        )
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
        magnify.onActiveChange = nil
        magnify.onOverlayLayout = nil
        magnify.reset()
        stripTapFeedback.reset()
        revealWork?.cancel()
        hideWork?.cancel()
        stripShowWork?.cancel()
        stripShowWork = nil
        panelShowWork?.cancel()
        panelShowWork = nil
        stripHideWork?.cancel()
        stripHideWork = nil
        panelHideWork?.cancel()
        panelHideWork = nil
        removePanelMonitors()
        for observer in menuObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        menuObservers.removeAll()
        triggerPanel.orderOut(nil)
        stripPanel.orderOut(nil)
        magnifyOverlayPanel?.orderOut(nil)
        expandedPanel.orderOut(nil)
        hoverLabelPanel?.orderOut(nil)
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
                // If the pointer is already resting inside the newly shown trigger (e.g. the
                // user clicked the bottom strip right before the app entered full screen), the
                // tracking-area enter fired by ordering the panel in is stale, not a gesture.
                if phase.isHidden {
                    edgeTriggerGate.triggerShown(pointerInside: pointerInsideTrigger())
                }
                triggerPanel.setFrame(layout.triggerFrame, display: true)
                triggerPanel.orderFrontRegardless()

            case .hideTrigger:
                edgeTriggerGate.triggerHidden()
                triggerPanel.orderOut(nil)

            case .showStrip:
                magnifyOverlayPanel?.orderOut(nil)
                stripPanel.setFrame(layout.stripFrame, display: true)
                stripPanel.orderFrontRegardless()
                presentStripContent()
                logger.log("strip_shown", baseLogFields.merging([
                    "state": phase.rawValue,
                    "trigger_visible": triggerPanel.isVisible,
                    "strip_visible": stripPanel.isVisible,
                    "panel_visible": expandedPanel.isVisible,
                    "frontmost": frontmostAppInfo(),
                    "pointer_cg": pointerCGArray()
                ]) { _, new in new })

            case .hideStrip:
                resetMagnification()
                stripTapFeedback.reset()
                hideHoverLabel()
                let wasVisible = stripPanel.isVisible
                dismissStripContent(wasVisible: wasVisible)

            case .showPanel(let focusSearch):
                resetMagnification()
                hideHoverLabel()
                expandedPanel.setFrame(layout.panelFrame, display: true)
                expandedPanel.orderFrontRegardless()
                presentPanelContent()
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
                    "pointer_cg": pointerCGArray()
                ]) { _, new in new })
                scheduleKeyStateLog()
                coordinator?.dockDidExpand(self)

            case .hidePanel:
                let wasVisible = expandedPanel.isVisible
                removePanelMonitors()
                dismissPanelContent(wasVisible: wasVisible)
            }
        }
    }

    // MARK: Presence transitions

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Orders the strip in on its hidden first frame, then flips the SwiftUI presence flag on the
    /// next display cycle so the fade/slide animation always starts from a rendered hidden state.
    private func presentStripContent() {
        stripHideWork?.cancel()
        stripHideWork = nil
        guard !stripPresentation.isShown else { return }
        setStripPresenceStyle(stateMachine.isFullscreen ? .fullscreenFast : .standard)
        stripShowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.destroyed, self.stripPanel.isVisible else { return }
            self.stripPresentation.isShown = true
        }
        stripShowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PanelMotion.showCommitDelay, execute: work)
    }

    /// Animates the strip out, then orders the window out so `isVisible` in the hide log is truthful.
    /// Pending work is cancelled if the strip is shown again before the fade finishes.
    private func dismissStripContent(wasVisible: Bool) {
        stripShowWork?.cancel()
        stripShowWork = nil
        stripHideWork?.cancel()
        stripHideWork = nil
        // Entering full screen flips the state machine before effects apply, so a desktop-revealed
        // strip retracts with the quick full-screen slide instead of the slower desktop fade.
        let style: PanelPresenceStyle = stateMachine.isFullscreen ? .fullscreenFast : .standard
        setStripPresenceStyle(style)
        stripPresentation.isShown = false
        guard wasVisible else {
            stripPanel.orderOut(nil)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.destroyed, !self.stripPresentation.isShown else { return }
            let stillVisible = self.stripPanel.isVisible
            self.stripPanel.orderOut(nil)
            guard stillVisible else { return }
            self.logger.log("strip_hidden", self.baseLogFields.merging([
                "state": self.phase.rawValue,
                "trigger_visible": self.triggerPanel.isVisible,
                "strip_visible": self.stripPanel.isVisible,
                "frontmost": frontmostAppInfo(),
                "pointer_cg": self.pointerCGArray()
            ]) { _, new in new })
        }
        stripHideWork = work
        let delay = PanelMotion.hideDuration(forPanel: false, reduceMotion: reduceMotion, style: style)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setStripPresenceStyle(_ style: PanelPresenceStyle) {
        guard stripPresentation.style != style else { return }
        stripPresentation.style = style
    }

    private func presentPanelContent() {
        panelHideWork?.cancel()
        panelHideWork = nil
        guard !panelPresentation.isShown else { return }
        panelShowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.destroyed, self.expandedPanel.isVisible else { return }
            self.panelPresentation.isShown = true
        }
        panelShowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PanelMotion.showCommitDelay, execute: work)
    }

    private func dismissPanelContent(wasVisible: Bool) {
        panelShowWork?.cancel()
        panelShowWork = nil
        panelHideWork?.cancel()
        panelHideWork = nil
        panelPresentation.isShown = false
        guard wasVisible else {
            expandedPanel.orderOut(nil)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.destroyed, !self.panelPresentation.isShown else { return }
            let stillVisible = self.expandedPanel.isVisible
            self.expandedPanel.orderOut(nil)
            guard stillVisible else { return }
            self.logger.log("panel_dismissed", self.baseLogFields.merging([
                "state": self.phase.rawValue,
                "panel_visible": self.expandedPanel.isVisible,
                "trigger_visible": self.triggerPanel.isVisible,
                "strip_visible": self.stripPanel.isVisible,
                "frontmost": frontmostAppInfo(),
                "app_is_active": NSApp.isActive
            ]) { _, new in new })
        }
        panelHideWork = work
        let delay = PanelMotion.hideDuration(forPanel: true, reduceMotion: reduceMotion)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
            if event.window === self.expandedPanel { return event }
            // A right-click context menu is a separate AppKit window; clicking one of its
            // items must not be mistaken for an outside click that dismisses the panel.
            if self.menuTrackingActive || self.isMenuWindow(event.window) { return event }
            self.dispatch(.dismiss, sourceEvent: "outside_click_local")
            return event
        }
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.keyCode == 53, self.phase == .expanded else { return event }
            // Inline editors (folder rename, icon picker) claim Escape first; only an unclaimed
            // Escape dismisses the whole panel.
            if let interceptor = self.model.panelEscapeInterceptor, interceptor() {
                return nil
            }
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

    /// AppKit menu windows (context menus, popup menus) sit above the expanded panel's level.
    private func isMenuWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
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

    private func pointerInsideTrigger() -> Bool {
        layout.triggerFrame.contains(NSEvent.mouseLocation)
    }

    private func pointerInsideEdgeTargets() -> Bool {
        if menuTrackingActive || stripInteractionActive { return true }
        let pointer = NSEvent.mouseLocation
        return layout.stripFrame.contains(pointer) || layout.triggerFrame.contains(pointer)
    }

    private func pointerCGArray() -> [Double] {
        let pointer = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return [Double(pointer.x), Double(primaryHeight - pointer.y)]
    }
}
