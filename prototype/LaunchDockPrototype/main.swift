import AppKit
import CoreGraphics
import QuartzCore
import ApplicationServices

// MARK: - Arguments

let arguments = CommandLine.arguments

func argValue(_ flag: String, default defaultValue: String) -> String {
    if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count {
        return arguments[index + 1]
    }
    return defaultValue
}

enum ProtoEdge: String {
    case left, right, bottom, top
}

// MARK: - JSONL logger

final class ProtoLogger {
    private let path: String
    private let queue = DispatchQueue(label: "com.launchdock.prototype.logger")
    private let formatter: ISO8601DateFormatter

    init(path: String) {
        self.path = path
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = formatter

        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
    }

    func log(_ event: String, _ fields: [String: Any] = [:]) {
        var payload: [String: Any] = [
            "ts": formatter.string(from: Date()),
            "event": event
        ]
        for (key, value) in fields {
            payload[key] = value
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        queue.sync {
            guard let handle = FileHandle(forWritingAtPath: self.path) else { return }
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            handle.closeFile()
        }
    }
}

// MARK: - Geometry helpers

func rectArray(_ rect: NSRect) -> [Double] {
    [
        Double(rect.origin.x),
        Double(rect.origin.y),
        Double(rect.width),
        Double(rect.height)
    ]
}

// MARK: - Non-activating panel

final class DockPanel: NSPanel {
    init(frame: NSRect, level: NSWindow.Level, label: String) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.title = label
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .none
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Set the level last: NSPanel.isFloatingPanel resets level to .floating.
        self.level = level
        self.setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Most windows are constrained to the visible frame (below the menu bar / above the Dock).
    // The prototype trigger must be able to sit flush with the physical screen edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

// MARK: - Tracking view

final class TrackingView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var onClick: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // Decorative subviews must never steal clicks from the tracking surface.
    override func hitTest(_ point: NSPoint) -> NSView? {
        self
    }

    override func mouseEntered(with event: NSEvent) {
        onEnter?()
    }

    override func mouseExited(with event: NSEvent) {
        onExit?()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

// MARK: - UI helpers

func makeLabel(
    _ text: String,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = .white,
    alignment: NSTextAlignment = .center
) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = NSFont.systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.alignment = alignment
    label.isSelectable = false
    label.drawsBackground = false
    label.isBordered = false
    label.lineBreakMode = .byTruncatingTail
    return label
}

func styleLayer(
    _ view: NSView,
    color: NSColor,
    cornerRadius: CGFloat,
    maskedCorners: CACornerMask? = nil
) {
    view.wantsLayer = true
    view.layer?.backgroundColor = color.cgColor
    view.layer?.cornerRadius = cornerRadius
    view.layer?.masksToBounds = true
    if let maskedCorners {
        view.layer?.maskedCorners = maskedCorners
    }
}

let statusBarRaw = Int(NSWindow.Level.statusBar.rawValue)
let triggerLevel = NSWindow.Level(rawValue: statusBarRaw + 1)
let stripLevel = NSWindow.Level(rawValue: statusBarRaw + 2)
let panelLevel = NSWindow.Level(rawValue: statusBarRaw + 3)

// MARK: - App delegate

final class PrototypeAppDelegate: NSObject, NSApplicationDelegate {
    enum VisibilityState: String {
        case concealed
        case revealed
        case expanded
    }

    let logger: ProtoLogger
    let edge: ProtoEdge

    var primaryScreen: NSScreen!
    var triggerPanel: DockPanel!
    var stripPanel: DockPanel!
    var expandedPanel: DockPanel!

    var triggerFrame: NSRect = .zero
    var stripFrame: NSRect = .zero
    var expandedFrame: NSRect = .zero

    var state: VisibilityState = .concealed
    var pendingReveal: DispatchWorkItem?
    var pendingHide: DispatchWorkItem?
    var spaceObserver: NSObjectProtocol?

    init(logger: ProtoLogger, edge: ProtoEdge) {
        self.logger = logger
        self.edge = edge
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        guard let screen = NSScreen.screens.first else {
            logger.log("fatal_no_screen", ["role": "launcher"])
            NSApp.terminate(nil)
            return
        }
        primaryScreen = screen
        computeGeometry(for: screen)
        buildTrigger()
        buildStrip()
        buildExpandedPanel()

        logger.log("startup", [
            "role": "launcher",
            "pid": Int(getpid()),
            "edge": edge.rawValue,
            "ax_trusted_for_prototype": AXIsProcessTrusted(),
            "screen_count": NSScreen.screens.count,
            "primary_screen_frame_appkit": rectArray(screen.frame),
            "primary_visible_frame_appkit": rectArray(screen.visibleFrame),
            "all_screen_frames_appkit": NSScreen.screens.map { rectArray($0.frame) },
            "trigger_frame_appkit": rectArray(triggerFrame),
            "strip_frame_appkit": rectArray(stripFrame),
            "expanded_frame_appkit": rectArray(expandedFrame),
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray(),
            "frontmost": frontmostInfo(),
            "window_levels": [
                "trigger": Int(triggerPanel.level.rawValue),
                "strip": Int(stripPanel.level.rawValue),
                "expanded": Int(expandedPanel.level.rawValue)
            ],
            "collection_behavior_raw": String(triggerPanel.collectionBehavior.rawValue)
        ])

        triggerPanel.orderFrontRegardless()
        logger.log("trigger_visible", [
            "state": state.rawValue,
            "trigger_visible": triggerPanel.isVisible,
            "trigger_window_number": triggerPanel.windowNumber,
            "frontmost": frontmostInfo(),
            "windows": snapshotWindows()
        ])

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.logger.log("space_changed", [
                "state": self.state.rawValue,
                "frontmost": self.frontmostInfo(),
                "windows": self.snapshotWindows()
            ])
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
    }

    // MARK: Geometry

    private func computeGeometry(for screen: NSScreen) {
        let frame = screen.frame
        let topInset = max(0, frame.maxY - screen.visibleFrame.maxY)
        let usableHeight = frame.height - topInset
        let width = frame.width
        let height = frame.height

        switch edge {
        case .left:
            triggerFrame = NSRect(x: frame.minX, y: frame.minY, width: 4, height: usableHeight)
            let stripWidth = min(76, width * 0.2)
            let stripHeight = min(460, usableHeight - 80)
            stripFrame = NSRect(
                x: frame.minX,
                y: frame.minY + (usableHeight - stripHeight) / 2,
                width: stripWidth,
                height: stripHeight
            )
            let panelWidth = min(580, width * 0.55)
            expandedFrame = NSRect(x: frame.minX, y: frame.minY, width: panelWidth, height: height)

        case .right:
            triggerFrame = NSRect(x: frame.maxX - 4, y: frame.minY, width: 4, height: usableHeight)
            let stripWidth = min(76, width * 0.2)
            let stripHeight = min(460, usableHeight - 80)
            stripFrame = NSRect(
                x: frame.maxX - stripWidth,
                y: frame.minY + (usableHeight - stripHeight) / 2,
                width: stripWidth,
                height: stripHeight
            )
            let panelWidth = min(580, width * 0.55)
            expandedFrame = NSRect(x: frame.maxX - panelWidth, y: frame.minY, width: panelWidth, height: height)

        case .bottom:
            triggerFrame = NSRect(x: frame.minX, y: frame.minY, width: width, height: 4)
            let stripWidth = min(460, width - 80)
            let stripHeight: CGFloat = 76
            stripFrame = NSRect(
                x: frame.minX + (width - stripWidth) / 2,
                y: frame.minY,
                width: stripWidth,
                height: stripHeight
            )
            let panelHeight = min(440, height * 0.55)
            expandedFrame = NSRect(x: frame.minX, y: frame.minY, width: width, height: panelHeight)

        case .top:
            triggerFrame = NSRect(x: frame.minX, y: frame.maxY - 4, width: width, height: 4)
            let stripWidth = min(460, width - 80)
            let stripHeight: CGFloat = 76
            stripFrame = NSRect(
                x: frame.minX + (width - stripWidth) / 2,
                y: frame.maxY - stripHeight,
                width: stripWidth,
                height: stripHeight
            )
            let panelHeight = min(440, height * 0.55)
            expandedFrame = NSRect(x: frame.minX, y: frame.maxY - panelHeight, width: width, height: panelHeight)
        }
    }

    // MARK: Window construction

    private func buildTrigger() {
        let panel = DockPanel(frame: triggerFrame, level: triggerLevel, label: "LaunchDockTrigger")
        let view = TrackingView(frame: NSRect(origin: .zero, size: triggerFrame.size))
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        // Nearly transparent, but not alpha 0, so it reliably participates in hit testing.
        view.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.01).cgColor
        view.onEnter = { [weak self] in self?.triggerEntered() }
        view.onExit = { [weak self] in self?.triggerExited() }
        panel.contentView = view
        triggerPanel = panel
    }

    private func buildStrip() {
        let panel = DockPanel(frame: stripFrame, level: stripLevel, label: "LaunchDockStrip")
        let w = stripFrame.width
        let h = stripFrame.height
        let view = TrackingView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        view.autoresizingMask = [.width, .height]

        let corners: CACornerMask
        switch edge {
        case .left: corners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case .right: corners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case .bottom: corners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        case .top: corners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        styleLayer(
            view,
            color: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 0.88),
            cornerRadius: 20,
            maskedCorners: corners
        )

        let tileColors: [NSColor] = [.systemBlue, .systemTeal, .systemOrange, .systemPurple, .systemPink, .systemGreen]
        let tileSize: CGFloat = 24
        let gap: CGFloat = 8
        let columns = 2
        let gridWidth = CGFloat(columns) * tileSize + CGFloat(columns - 1) * gap
        let gridX = (w - gridWidth) / 2
        let gridTop = h - 28
        for index in 0..<6 {
            let row = index / columns
            let column = index % columns
            let x = gridX + CGFloat(column) * (tileSize + gap)
            let y = gridTop - CGFloat(row + 1) * tileSize - CGFloat(row) * gap
            let tile = NSView(frame: NSRect(x: x, y: y, width: tileSize, height: tileSize))
            styleLayer(tile, color: tileColors[index].withAlphaComponent(0.92), cornerRadius: 7)
            view.addSubview(tile)
        }

        let title = makeLabel("启动台", size: 15, weight: .semibold)
        title.frame = NSRect(x: 4, y: h * 0.5 - 8, width: w - 8, height: 22)
        title.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        view.addSubview(title)

        let subtitle = makeLabel("LaunchDock", size: 9, weight: .medium, color: NSColor(white: 1, alpha: 0.55))
        subtitle.frame = NSRect(x: 4, y: h * 0.5 - 28, width: w - 8, height: 16)
        subtitle.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        view.addSubview(subtitle)

        let hint = makeLabel("点击展开", size: 10, weight: .medium, color: NSColor(white: 1, alpha: 0.72))
        hint.frame = NSRect(x: 4, y: 26, width: w - 8, height: 16)
        hint.autoresizingMask = [.width, .maxYMargin]
        view.addSubview(hint)

        view.onEnter = { [weak self] in self?.stripEntered() }
        view.onExit = { [weak self] in self?.stripExited() }
        view.onClick = { [weak self] in self?.stripClicked() }
        panel.contentView = view
        stripPanel = panel
    }

    private func buildExpandedPanel() {
        let panel = DockPanel(frame: expandedFrame, level: panelLevel, label: "LaunchDockExpanded")
        let w = expandedFrame.width
        let h = expandedFrame.height
        let view = TrackingView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        view.autoresizingMask = [.width, .height]

        let corners: CACornerMask
        switch edge {
        case .left: corners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case .right: corners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case .bottom: corners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        case .top: corners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        styleLayer(
            view,
            color: NSColor(srgbRed: 0.055, green: 0.065, blue: 0.095, alpha: 0.95),
            cornerRadius: 24,
            maskedCorners: corners
        )

        let inset: CGFloat = 40
        let contentWidth = w - inset * 2

        let title = makeLabel("启动台", size: 34, weight: .bold, alignment: .left)
        title.frame = NSRect(x: inset, y: h - 92, width: contentWidth, height: 46)
        title.autoresizingMask = [.width, .minYMargin]
        view.addSubview(title)

        let subtitle = makeLabel(
            "LaunchDock 最小原型 · 贴边展开面板",
            size: 14,
            weight: .regular,
            color: NSColor(white: 1, alpha: 0.62),
            alignment: .left
        )
        subtitle.frame = NSRect(x: inset, y: h - 124, width: contentWidth, height: 22)
        subtitle.autoresizingMask = [.width, .minYMargin]
        view.addSubview(subtitle)

        let names = ["Safari", "邮件", "备忘录", "日历", "设计", "开发", "工具", "游戏", "音乐", "照片", "终端", "文件夹"]
        let glyphs = ["S", "邮", "备", "历", "设", "开", "工", "游", "音", "照", "终", "文"]
        let colors: [NSColor] = [
            .systemBlue, .systemTeal, .systemYellow, .systemRed,
            .systemPurple, .systemIndigo, .systemOrange, .systemPink,
            .systemGreen, .systemCyan, .brown, .systemGray
        ]
        let columns = 4
        let tileSize: CGFloat = 94
        let columnGap = (contentWidth - CGFloat(columns) * tileSize) / CGFloat(max(columns - 1, 1))
        let rowStep: CGFloat = 140
        let firstRowTop = h - 172
        for index in 0..<names.count {
            let row = index / columns
            let column = index % columns
            let x = inset + CGFloat(column) * (tileSize + columnGap)
            let tileY = firstRowTop - CGFloat(row) * rowStep - tileSize
            if tileY < 80 { continue }

            let tile = NSView(frame: NSRect(x: x, y: tileY, width: tileSize, height: tileSize))
            styleLayer(tile, color: colors[index].withAlphaComponent(0.92), cornerRadius: 22)
            view.addSubview(tile)

            let glyph = makeLabel(glyphs[index], size: 30, weight: .semibold, color: NSColor(white: 1, alpha: 0.92))
            glyph.frame = NSRect(x: 0, y: (tileSize - 38) / 2, width: tileSize, height: 38)
            tile.addSubview(glyph)

            let label = makeLabel(names[index], size: 12, weight: .medium, color: NSColor(white: 1, alpha: 0.82))
            label.frame = NSRect(x: x - 8, y: tileY - 24, width: tileSize + 16, height: 18)
            view.addSubview(label)
        }

        let footer = makeLabel(
            "最小原型：验证全屏应用下贴边浮现与点击展开",
            size: 11,
            weight: .regular,
            color: NSColor(white: 1, alpha: 0.45),
            alignment: .left
        )
        footer.frame = NSRect(x: inset, y: 30, width: contentWidth, height: 18)
        footer.autoresizingMask = [.width, .maxYMargin]
        view.addSubview(footer)

        panel.contentView = view
        expandedPanel = panel
    }

    // MARK: State machine

    private func triggerEntered() {
        logger.log("trigger_enter", [
            "state": state.rawValue,
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray(),
            "trigger_visible": triggerPanel.isVisible,
            "frontmost": frontmostInfo()
        ])
        pendingHide?.cancel()
        guard state == .concealed else { return }
        pendingReveal?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reveal() }
        pendingReveal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func triggerExited() {
        logger.log("trigger_exit", [
            "state": state.rawValue,
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray()
        ])
        guard state == .revealed else { return }
        scheduleHide()
    }

    private func stripEntered() {
        pendingHide?.cancel()
        pendingReveal?.cancel()
        logger.log("strip_enter", [
            "state": state.rawValue,
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray()
        ])
    }

    private func stripExited() {
        logger.log("strip_exit", [
            "state": state.rawValue,
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray()
        ])
        guard state == .revealed else { return }
        scheduleHide()
    }

    private func stripClicked() {
        logger.log("strip_clicked", [
            "state": state.rawValue,
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray()
        ])
        expand()
    }

    private func reveal() {
        guard state == .concealed else { return }
        state = .revealed
        stripPanel.orderFrontRegardless()
        logger.log("strip_shown", [
            "state": state.rawValue,
            "trigger_visible": triggerPanel.isVisible,
            "strip_visible": stripPanel.isVisible,
            "strip_window_number": stripPanel.windowNumber,
            "frontmost": frontmostInfo(),
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray(),
            "windows": snapshotWindows()
        ])
    }

    private func scheduleHide() {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.concealIfPointerOutside() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func concealIfPointerOutside() {
        guard state == .revealed else { return }
        let pointer = NSEvent.mouseLocation
        if stripFrame.contains(pointer) || triggerFrame.contains(pointer) {
            logger.log("hide_skipped_pointer_inside", [
                "state": state.rawValue,
                "pointer_appkit": pointerAppKitArray(),
                "pointer_cg": pointerCGArray()
            ])
            return
        }
        conceal()
    }

    private func conceal() {
        guard state == .revealed else { return }
        pendingHide?.cancel()
        pendingReveal?.cancel()
        stripPanel.orderOut(nil)
        state = .concealed
        logger.log("strip_hidden", [
            "state": state.rawValue,
            "trigger_visible": triggerPanel.isVisible,
            "strip_visible": stripPanel.isVisible,
            "frontmost": frontmostInfo(),
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray()
        ])
    }

    private func expand() {
        guard state == .revealed else { return }
        pendingHide?.cancel()
        pendingReveal?.cancel()
        state = .expanded
        stripPanel.orderOut(nil)
        expandedPanel.orderFrontRegardless()
        logger.log("panel_expanded", [
            "state": state.rawValue,
            "trigger_visible": triggerPanel.isVisible,
            "strip_visible": stripPanel.isVisible,
            "panel_visible": expandedPanel.isVisible,
            "panel_window_number": expandedPanel.windowNumber,
            "panel_frame_appkit": rectArray(expandedFrame),
            "frontmost": frontmostInfo(),
            "pointer_appkit": pointerAppKitArray(),
            "pointer_cg": pointerCGArray(),
            "windows": snapshotWindows()
        ])
    }

    // MARK: Evidence helpers

    private func frontmostInfo() -> [String: Any] {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return ["name": "", "bundle_id": "", "pid": -1]
        }
        return [
            "name": app.localizedName ?? "",
            "bundle_id": app.bundleIdentifier ?? "",
            "pid": Int(app.processIdentifier)
        ]
    }

    private func pointerAppKitArray() -> [Double] {
        let pointer = NSEvent.mouseLocation
        return [Double(pointer.x), Double(pointer.y)]
    }

    private func pointerCGArray() -> [Double] {
        let pointer = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return [Double(pointer.x), Double(primaryHeight - pointer.y)]
    }

    private func snapshotWindows() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var result: [[String: Any]] = []
        for item in raw.prefix(16) {
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let layer = item[kCGWindowLayer as String] as? Int ?? -999
            let number = item[kCGWindowNumber as String] as? Int ?? -1
            let onscreen = item[kCGWindowIsOnscreen as String] as? Bool ?? false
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

// MARK: - Entry point

let logPath = argValue("--log", default: "/tmp/launchdock_proto.log")
let edgeRaw = argValue("--edge", default: "left")
let logger = ProtoLogger(path: logPath)
let edge = ProtoEdge(rawValue: edgeRaw) ?? .left
let app = NSApplication.shared
let delegate = PrototypeAppDelegate(logger: logger, edge: edge)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
