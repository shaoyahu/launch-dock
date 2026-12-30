import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import Carbon
import ServiceManagement
import LaunchDockCore

// MARK: - Options & logging

struct AppOptions {
    let configDirectory: URL
    let logURL: URL?
    let showSettings: Bool

    static func parse(_ arguments: [String]) -> AppOptions {
        var configDir: URL?
        var logPath: String?
        var showSettings = false
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--show-settings":
                showSettings = true
            case "--config-dir":
                if index + 1 < arguments.count {
                    configDir = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
                    index += 1
                }
            case "--log":
                if index + 1 < arguments.count {
                    logPath = arguments[index + 1]
                    index += 1
                }
            default:
                break
            }
            index += 1
        }
        return AppOptions(
            configDirectory: configDir ?? ConfigStore.defaultDirectory(),
            logURL: logPath.map { URL(fileURLWithPath: $0) },
            showSettings: showSettings
        )
    }
}

final class AppLogger {
    private let url: URL?
    private let queue = DispatchQueue(label: "com.launchdock.app.logger", qos: .utility)
    private let formatter = ISO8601DateFormatter()
    private var handle: FileHandle?

    init(url: URL?) {
        self.url = url
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let url else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = FileHandle(forWritingAtPath: url.path)
        handle?.seekToEndOfFile()
    }

    deinit {
        try? handle?.close()
    }

    /// Serializes and writes on a background queue so main-thread UI work never waits on disk I/O.
    func log(_ event: String, _ fields: [String: Any] = [:]) {
        guard url != nil else { return }
        let timestamp = Date()
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            var payload: [String: Any] = ["ts": self.formatter.string(from: timestamp), "event": event]
            for (key, value) in fields { payload[key] = value }
            guard JSONSerialization.isValidJSONObject(payload),
                  let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                  let line = String(data: data, encoding: .utf8) else { return }
            handle.write(Data((line + "\n").utf8))
        }
    }

    /// Blocks until queued log lines are on disk (used right before process exit).
    func flush() {
        guard url != nil else { return }
        queue.sync {}
    }
}

func rectArray(_ rect: CGRect) -> [Double] {
    [Double(rect.origin.x), Double(rect.origin.y), Double(rect.width), Double(rect.height)]
}

func frontmostAppInfo() -> [String: Any] {
    guard let app = NSWorkspace.shared.frontmostApplication else {
        return ["name": "", "bundle_id": "", "pid": -1]
    }
    return [
        "name": app.localizedName ?? "",
        "bundle_id": app.bundleIdentifier ?? "",
        "pid": Int(app.processIdentifier)
    ]
}

// MARK: - Displays

final class DisplayManager {
    func currentDisplays() -> [ScreenGeometry] {
        let screens = NSScreen.screens
        var result: [ScreenGeometry] = []
        for (index, screen) in screens.enumerated() {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let displayID = CGDirectDisplayID(number.uint32Value)
            let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID).takeRetainedValue()
            let uuid = CFUUIDCreateString(nil, cfUUID) as String
            result.append(
                ScreenGeometry(
                    uuid: uuid,
                    name: screen.localizedName,
                    frame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    safeAreaTop: screen.safeAreaInsets.top,
                    isBuiltin: CGDisplayIsBuiltin(displayID) != 0,
                    isPrimary: index == 0,
                    cgFrame: CGDisplayBounds(displayID)
                )
            )
        }
        return result
    }
}

// MARK: - Native Dock preferences

enum NativeDockPrefsReader {
    static func read() -> NativeDockPrefs {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        func boolValue(_ key: String, default defaultValue: Bool) -> Bool {
            if let value = domain[key] as? Bool { return value }
            if let value = domain[key] as? NSNumber { return value.boolValue }
            return defaultValue
        }
        func doubleValue(_ key: String, default defaultValue: CGFloat) -> CGFloat {
            if let value = domain[key] as? NSNumber { return CGFloat(value.doubleValue) }
            if let value = domain[key] as? Double { return CGFloat(value) }
            if let value = domain[key] as? Int { return CGFloat(value) }
            return defaultValue
        }
        return NativeDockPrefs(
            autohide: boolValue("autohide", default: false),
            orientation: NativeDockCalculator.normalizedOrientation(domain["orientation"] as? String),
            tilesize: doubleValue("tilesize", default: 48),
            magnification: boolValue("magnification", default: false),
            largesize: doubleValue("largesize", default: 80)
        )
    }
}

// MARK: - Public window / Accessibility observations

enum WindowListSnapshot {
    /// Parses `CGWindowListCopyWindowInfo`. Returns nil when the window-server query fails so
    /// callers can distinguish "no windows" from "could not read".
    static func snapshots(options: CGWindowListOption) -> [WindowSnapshot]? {
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return WindowSnapshotParser.snapshots(
            fromWindowInfo: raw,
            onScreenOnly: options.contains(.optionOnScreenOnly)
        )
    }
}

enum AXRead {
    static func raw(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: CFString) -> String? {
        raw(element, attribute) as? String
    }

    /// AX position/size in top-left global display coordinates (same space as CG window bounds).
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionRef = raw(element, kAXPositionAttribute as CFString),
              let sizeRef = raw(element, kAXSizeAttribute as CFString),
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionRef as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}

// MARK: - Fullscreen monitor

final class FullscreenMonitor {
    private let displaysProvider: () -> [ScreenGeometry]
    private let queue = DispatchQueue(label: "com.launchdock.fullscreen-monitor", qos: .utility)
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private(set) var current: Set<String> = []
    var onChange: ((Set<String>) -> Void)?
    /// Called on the main thread after a scan triggered by a Space change was applied, even when
    /// the full-screen set is unchanged. Visible dock panels are bound to the active Space, so
    /// the coordinator uses this to re-assert them on the newly active Space.
    var onSpaceSettled: (() -> Void)?

    // Main-thread owned lifecycle state.
    private var started = false
    private var inFlight = false
    private var generation = 0
    private var removalFallback: DispatchWorkItem?
    // Queue-owned cache so normal window lists never trigger per-app LaunchServices queries.
    private var regularPolicyCache: [Int32: Bool] = [:]
    // Queue-owned: candidate apps observed frontmost with a readable, empty AX window list.
    // Such apps do not expose their windows through Accessibility, so the active-Space filter
    // must keep the geometry fallback for them instead of treating every window as off-Space.
    private var axOpaquePIDs: Set<Int32> = []

    init(displaysProvider: @escaping () -> [ScreenGeometry]) {
        self.displaysProvider = displaysProvider
    }

    func start() {
        guard !started else { return }
        started = true
        generation += 1
        refresh()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleSpaceChange()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
    }

    func stop() {
        started = false
        generation += 1
        inFlight = false
        removalFallback?.cancel()
        removalFallback = nil
        timer?.invalidate()
        timer = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    /// A Space change must never be dropped behind an in-flight periodic scan: that scan belongs
    /// to the previous Space. Invalidate its generation, then start a fresh scan immediately.
    private func handleSpaceChange() {
        guard started else { return }
        generation += 1
        inFlight = false
        refresh(reason: .spaceChange)
    }

    func refresh() {
        refresh(reason: .periodic)
    }

    private func refresh(reason: FullscreenScanReason) {
        guard started, !inFlight else { return }
        inFlight = true
        let gen = generation
        let displays = displaysProvider()
        let ownPID = getpid()
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Window enumeration and activation-policy lookups can block on LaunchServices; run them
        // on a private queue and only hop back to main when the fullscreen set actually changes.
        queue.async { [weak self] in
            guard let self else { return }
            let windows = Self.windowSnapshots()
            let candidates = FullscreenHeuristic.candidateOwnerPIDs(windows: windows, displays: displays, ownPID: ownPID)
            // Resolve activation policy only for the few windows that look full-screen. This
            // ignores background helpers while avoiding synchronous XPC for every running app.
            var regularPIDs = Set<Int32>()
            var nextCache: [Int32: Bool] = [:]
            for pid in candidates {
                let isRegular: Bool
                if let cached = self.regularPolicyCache[pid] {
                    isRegular = cached
                } else {
                    isRegular = NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
                }
                nextCache[pid] = isRegular
                if isRegular { regularPIDs.insert(pid) }
            }
            self.regularPolicyCache = nextCache
            var found = Set<String>()
            if !regularPIDs.isEmpty {
                // With Accessibility granted:
                // (a) veto geometry matches whose window button says the window is zoomed/filled
                //     instead of in a native full-screen Space (unreadable windows keep the
                //     geometry fallback), and
                // (b) drop windows of inactive Spaces — kAXWindowsAttribute only lists windows on
                //     the active Space of their display, while CGWindowList still reports every
                //     Space's windows as onscreen. Without this, a full-screen app left running
                //     in its own Space keeps the desktop marked full-screen after a Space switch.
                let trusted = AccessibilityPermission.isTrusted()
                var verdicts: [FullscreenWindowVerdict] = []
                var axWindowsByPID: [Int32: [CGRect]] = [:]
                if trusted {
                    let survey = Self.accessibilitySurvey(for: regularPIDs)
                    verdicts = survey.verdicts
                    axWindowsByPID = survey.activeSpaceFrames
                    for pid in regularPIDs {
                        guard let frames = survey.activeSpaceFrames[pid] else { continue }
                        if frames.isEmpty {
                            // A frontmost app with candidate windows but no AX windows cannot
                            // expose its windows through Accessibility; treat it as opaque.
                            if pid == frontmostPID {
                                self.axOpaquePIDs.insert(pid)
                            }
                        } else {
                            self.axOpaquePIDs.remove(pid)
                        }
                    }
                    self.axOpaquePIDs.formIntersection(candidates)
                }
                var verifiedWindows = FullscreenHeuristic.verifyingNativeFullscreen(
                    windows: windows,
                    verdicts: verdicts,
                    displays: displays
                )
                if trusted {
                    verifiedWindows = FullscreenHeuristic.restrictingToActiveSpace(
                        windows: verifiedWindows,
                        axWindowsByPID: axWindowsByPID,
                        exemptPIDs: self.axOpaquePIDs
                    )
                } else if displays.count == 1 {
                    // Single-display fallback without Accessibility: only the frontmost app can
                    // be showing on the active Space. Multi-display setups keep the geometry
                    // heuristic because the system-wide frontmost app may live on another
                    // display while this one shows a full-screen Space.
                    verifiedWindows = FullscreenHeuristic.restrictingToFrontmostApp(
                        windows: verifiedWindows,
                        frontmostPID: frontmostPID
                    )
                }
                found = FullscreenHeuristic.fullscreenDisplayUUIDs(
                    windows: verifiedWindows,
                    displays: displays,
                    ownPID: ownPID,
                    ownerPIDs: regularPIDs
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                self.inFlight = false
                // Periodic scans never drop a display from the full-screen set (see
                // FullscreenScanPolicy); the Space-change scan or the grace fallback applies it.
                let resolved = FullscreenScanPolicy.resolve(current: self.current, scanned: found, reason: reason)
                if resolved.heldRemoval {
                    self.scheduleRemovalFallback()
                } else {
                    self.cancelRemovalFallback()
                }
                if resolved.applied != self.current {
                    self.current = resolved.applied
                    self.onChange?(resolved.applied)
                }
                if reason == .spaceChange {
                    self.onSpaceSettled?()
                }
            }
        }
    }

    private func scheduleRemovalFallback() {
        guard removalFallback == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.removalFallback = nil
            guard self.started else { return }
            if self.inFlight {
                // Do not supersede an in-flight scan (it may be a Space-change scan whose
                // settle callback must still run); check again after the grace period.
                self.scheduleRemovalFallback()
                return
            }
            self.generation += 1
            self.refresh(reason: .forced)
        }
        removalFallback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func cancelRemovalFallback() {
        removalFallback?.cancel()
        removalFallback = nil
    }

    static func windowSnapshots() -> [WindowSnapshot] {
        WindowListSnapshot.snapshots(options: [.optionOnScreenOnly, .excludeDesktopElements]) ?? []
    }

    /// Accessibility snapshot of candidate apps.
    ///
    /// - `verdicts`: frame + whether the green button's subrole says the window is in a native
    ///   full-screen Space. Query failures contribute no verdict, leaving the geometry heuristic
    ///   untouched.
    /// - `activeSpaceFrames`: per-PID frames of the windows Accessibility reports for the active
    ///   Spaces, recorded only when the app's whole AX window list was readable. This list is the
    ///   only public signal of which windows belong to the currently active Space of a display.
    private struct AccessibilitySurvey {
        var verdicts: [FullscreenWindowVerdict] = []
        var activeSpaceFrames: [Int32: [CGRect]] = [:]
    }

    private static func accessibilitySurvey(for pids: Set<Int32>) -> AccessibilitySurvey {
        var survey = AccessibilitySurvey()
        for pid in pids {
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            guard let windows = AXRead.raw(appElement, kAXWindowsAttribute as CFString) as? [AXUIElement] else { continue }
            var frames: [CGRect] = []
            var readable = true
            for window in windows {
                guard let frame = AXRead.frame(of: window) else {
                    readable = false
                    continue
                }
                frames.append(frame)
                let subrole = fullscreenButtonSubrole(of: window)
                survey.verdicts.append(FullscreenWindowVerdict(
                    ownerPID: pid,
                    bounds: frame,
                    nativeFullscreen: FullscreenButtonSignal.isNativeFullscreen(subrole: subrole)
                ))
            }
            if readable {
                survey.activeSpaceFrames[pid] = frames
            }
        }
        return survey
    }

    private static func fullscreenButtonSubrole(of window: AXUIElement) -> String? {
        guard let buttonRef = AXRead.raw(window, kAXFullScreenButtonAttribute as CFString),
              CFGetTypeID(buttonRef) == AXUIElementGetTypeID() else { return nil }
        return AXRead.string(buttonRef as! AXUIElement, kAXSubroleAttribute as CFString)
    }
}

// MARK: - Global hotkey

private let launchDockHotKeySignature: OSType = 0x4C444B31
private let launchDockHotKeyID: UInt32 = 1

private func launchDockHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr,
          hotKeyID.signature == launchDockHotKeySignature,
          hotKeyID.id == launchDockHotKeyID else {
        return OSStatus(eventNotHandledErr)
    }
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async { center.fire() }
    return noErr
}

final class HotkeyCenter {
    var onHotKey: (() -> Void)?
    private(set) var lastStatus: OSStatus = noErr
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(_ config: HotkeyConfig) {
        unregister()
        guard config.enabled else { return }
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            launchDockHotKeyHandler,
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        guard installStatus == noErr else {
            lastStatus = installStatus
            return
        }
        let id = EventHotKeyID(signature: launchDockHotKeySignature, id: launchDockHotKeyID)
        lastStatus = RegisterEventHotKey(config.keyCode, config.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    func fire() {
        onHotKey?()
    }

    deinit {
        unregister()
    }
}

// MARK: - Login item

enum LoginItemManager {
    static func setEnabled(_ enabled: Bool) -> String? {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

// MARK: - Deep hide native Dock (opt-in, experimental; restores previous preferences)

final class DeepDockHider {
    private let engine: DeepDockHiderEngine
    private let logger: AppLogger

    var enabled: Bool { engine.enabled }
    var hasPendingBackup: Bool { engine.hasPendingBackup }

    init(configDirectory: URL, logger: AppLogger) {
        self.logger = logger
        let backupURL = configDirectory.appendingPathComponent("deep-hide-backup.json")
        self.engine = DeepDockHiderEngine(dependencies: .init(
            readDomain: {
                UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
            },
            readBackupData: {
                guard FileManager.default.fileExists(atPath: backupURL.path) else { return nil }
                return try Data(contentsOf: backupURL)
            },
            writeBackupData: { data in
                try FileManager.default.createDirectory(
                    at: backupURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: backupURL, options: .atomic)
            },
            removeBackupData: {
                try FileManager.default.removeItem(at: backupURL)
            },
            runCommand: { path, arguments in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let output = String(data: data, encoding: .utf8) ?? ""
                    return (process.terminationStatus, output)
                } catch {
                    return (-1, error.localizedDescription)
                }
            }
        ))
    }

    @discardableResult
    func setEnabled(_ newValue: Bool) -> String? {
        let wasEnabled = engine.enabled
        if let error = engine.setEnabled(newValue) {
            logger.log(newValue ? "deep_hide_failed" : "deep_hide_restore_failed", [
                "role": "launcher",
                "error": error
            ])
            return error
        }
        if newValue && !wasEnabled {
            logger.log("deep_hide_native_dock_enabled", ["role": "launcher"])
        } else if !newValue && wasEnabled {
            logger.log("deep_hide_native_dock_disabled", ["role": "launcher"])
        }
        return nil
    }

    @discardableResult
    func restoreIfNeeded() -> String? {
        let hadPendingState = engine.enabled || engine.hasPendingBackup
        if let error = engine.restoreIfNeeded() {
            logger.log("deep_hide_restore_failed", ["role": "launcher", "error": error])
            return error
        }
        if hadPendingState {
            logger.log("deep_hide_native_dock_restored", ["role": "launcher"])
        }
        return nil
    }
}
