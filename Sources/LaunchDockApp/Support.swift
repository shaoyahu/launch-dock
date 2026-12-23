import Foundation
import AppKit
import CoreGraphics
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

// MARK: - Fullscreen monitor

final class FullscreenMonitor {
    private let displaysProvider: () -> [ScreenGeometry]
    private let queue = DispatchQueue(label: "com.launchdock.fullscreen-monitor", qos: .utility)
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private(set) var current: Set<String> = []
    var onChange: ((Set<String>) -> Void)?

    // Main-thread owned lifecycle state.
    private var started = false
    private var inFlight = false
    private var generation = 0
    // Queue-owned cache so normal window lists never trigger per-app LaunchServices queries.
    private var regularPolicyCache: [Int32: Bool] = [:]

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
            self?.refresh()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
    }

    func stop() {
        started = false
        generation += 1
        inFlight = false
        timer?.invalidate()
        timer = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    func refresh() {
        guard started, !inFlight else { return }
        inFlight = true
        let gen = generation
        let displays = displaysProvider()
        let ownPID = getpid()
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
                found = FullscreenHeuristic.fullscreenDisplayUUIDs(
                    windows: windows,
                    displays: displays,
                    ownPID: ownPID,
                    ownerPIDs: regularPIDs
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                self.inFlight = false
                if found != self.current {
                    self.current = found
                    self.onChange?(found)
                }
            }
        }
    }

    static func windowSnapshots() -> [WindowSnapshot] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return raw.compactMap { item in
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let onscreen = (item[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
            let bounds = item[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let rect = CGRect(
                x: (bounds["X"] as? NSNumber)?.doubleValue ?? 0,
                y: (bounds["Y"] as? NSNumber)?.doubleValue ?? 0,
                width: (bounds["Width"] as? NSNumber)?.doubleValue ?? 0,
                height: (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
            )
            return WindowSnapshot(ownerPID: pid, ownerName: owner, layer: layer, bounds: rect, isOnscreen: onscreen)
        }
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
