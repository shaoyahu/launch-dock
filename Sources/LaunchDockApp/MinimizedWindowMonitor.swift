import Foundation
import AppKit
import ApplicationServices
import LaunchDockCore

/// Mirrors windows that were minimized to the native Dock.
///
/// Observes `AXWindowMiniaturized` / `AXWindowDeminiaturized` on eligible apps (regular apps and
/// accessory `.app` bundles that own normal windows), reads each minimized window's app + title
/// through public Accessibility APIs, and publishes display entries when that list changes.
/// Restoring writes `kAXMinimizedAttribute = false` on the retained window element.
///
/// AX reads are expensive (tens of milliseconds per app, with a 0.4 s timeout for hung apps), so
/// steady-state work is event-driven: a light 1.5 s timer only discovers new window-owning apps via
/// `CGWindowListCopyWindowInfo`, a safety sweep re-reads tracked apps every 10 ticks, and all AX
/// observer callbacks and workspace notifications are forwarded onto one private serial queue.
final class MinimizedWindowMonitor {
    private final class AppObservation {
        let pid: pid_t
        let appElement: AXUIElement
        let observer: AXObserver

        init(pid: pid_t, appElement: AXUIElement, observer: AXObserver) {
            self.pid = pid
            self.appElement = appElement
            self.observer = observer
        }
    }

    /// Called on the main thread whenever the mirrored list changes. Empty when inactive/untrusted.
    var onChange: (([MinimizedWindowEntry]) -> Void)?

    private let logger: AppLogger
    private let queue = DispatchQueue(label: "com.launchdock.minimized-windows", qos: .utility)
    private let discoveryInterval: TimeInterval = 1.5
    private let safetySweepTicks = 10

    // Hooks are owned by the main thread.
    private var hooksInstalled = false
    private var scanTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    // State owned by `queue`.
    private var active = false
    private var observations: [pid_t: AppObservation] = [:]
    /// Stable display order: apps are appended the first time they are observed/tracked.
    private var appOrder: [pid_t] = []
    private var snapshots: [pid_t: [MinimizedWindowCandidate<AXUIElement>]] = [:]
    private var tracker = MinimizedWindowTracker<AXUIElement>()
    private var lastPublished: [MinimizedWindowEntry] = []
    private var tickCount = 0
    private var pendingPIDs: Set<pid_t> = []
    private var pendingRefreshScheduled = false

    init(logger: AppLogger) {
        self.logger = logger
    }

    // MARK: Public API (main thread)

    /// Called from config/trust changes. Cheap; AX work is forwarded to the private queue.
    func update(enabled: Bool, trusted: Bool) {
        let shouldRun = enabled && trusted
        if shouldRun != hooksInstalled {
            hooksInstalled = shouldRun
            if shouldRun {
                installHooks()
            } else {
                removeHooks()
            }
        }
        queue.async { [weak self] in
            self?.applyUpdate(activeNow: shouldRun)
        }
    }

    /// Restores one mirrored window. `completion` runs on the main thread with success.
    func restore(id: String, completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            var restored = false
            if self.active, self.ensureTrusted() {
                let pid = self.tracker.pid(for: id)
                if let element = self.tracker.element(for: id) {
                    AXUIElementSetMessagingTimeout(element, 1.5)
                    restored = AXUIElementSetAttributeValue(
                        element,
                        kAXMinimizedAttribute as CFString,
                        kCFBooleanFalse
                    ) == .success
                    if restored, let pid {
                        // Drop the entry optimistically so the tile disappears with the click;
                        // the queued re-read below confirms the window state.
                        if var list = self.snapshots[pid] {
                            list.removeAll { CFEqual($0.element, element) }
                            self.snapshots[pid] = list
                        }
                        self.publishCurrent()
                    }
                }
                if let pid {
                    self.pendingPIDs.insert(pid)
                    self.schedulePendingRefresh()
                }
            }
            DispatchQueue.main.async { completion(restored) }
        }
    }

    /// Tears down observers and timers. Safe to call when inactive.
    func shutdown() {
        hooksInstalled = false
        removeHooks()
        queue.sync {
            self.resetQueueState()
            self.publish([])
        }
    }

    // MARK: Main-thread hooks

    private func installHooks() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self, self.active else { return }
                    if name == NSWorkspace.didTerminateApplicationNotification, let app {
                        self.removeApp(app.processIdentifier)
                    } else {
                        self.discoverCandidates(includeAllRegular: false)
                    }
                    self.publishCurrent()
                }
            }
            workspaceObservers.append(token)
        }
        let timer = Timer(timeInterval: discoveryInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard self.active, self.ensureTrusted() else { return }
                self.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
    }

    private func removeHooks() {
        scanTimer?.invalidate()
        scanTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    // MARK: Queue-side state

    private func applyUpdate(activeNow: Bool) {
        if activeNow {
            guard !active else { return }
            active = true
            logger.log("minimized_window_mirror_started", ["role": "launcher"])
            initialReconcile()
        } else {
            guard active else {
                publish([])
                return
            }
            resetQueueState()
            publish([])
            logger.log("minimized_window_mirror_stopped", ["role": "launcher", "reason": "disabled_or_untrusted"])
        }
    }

    private func resetQueueState() {
        active = false
        tickCount = 0
        pendingRefreshScheduled = false
        pendingPIDs.removeAll()
        teardownObservations()
        appOrder.removeAll()
        snapshots.removeAll()
        tracker.removeAll()
    }

    private func ensureTrusted() -> Bool {
        guard active else { return false }
        if AccessibilityPermission.isTrusted() { return true }
        resetQueueState()
        publish([])
        logger.log("minimized_window_mirror_stopped", ["role": "launcher", "reason": "permission_revoked"])
        return false
    }

    // MARK: App discovery

    /// Regular apps always qualify; accessory (menu-bar) helpers only when they are real `.app`
    /// bundles (XPC/WebKit helpers own windows but are never minimized as user-facing apps).
    private func runningEligibleApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, app.processIdentifier != getpid() else { return false }
            if app.bundleIdentifier == "com.apple.dock" { return false }
            switch app.activationPolicy {
            case .regular:
                return true
            case .accessory:
                return app.bundleURL?.pathExtension == "app"
            default:
                return false
            }
        }
    }

    /// PIDs that currently own at least one normal (layer 0) window, including minimized windows
    /// (CGWindowList keeps them listed as off-screen layer-0 windows).
    private func layerZeroWindowPIDs() -> Set<pid_t> {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        var pids = Set<pid_t>()
        for window in list {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"],
                  width >= 40, height >= 40 else { continue }
            pids.insert(pid)
        }
        return pids
    }

    private func eligibleAppsByPID() -> [pid_t: NSRunningApplication] {
        var result: [pid_t: NSRunningApplication] = [:]
        for app in runningEligibleApps() {
            result[app.processIdentifier] = app
        }
        return result
    }

    /// Prunes terminated apps and adds observations/snapshots for newly eligible window owners.
    /// - Parameter includeAllRegular: true for the first pass, so regular apps that already have
    ///   minimized windows (even hidden ones) are picked up regardless of CGWindowList filtering.
    private func discoverCandidates(includeAllRegular: Bool) {
        guard active, ensureTrusted() else { return }
        let appsByPID = eligibleAppsByPID()
        let deadPIDs = appOrder.filter { appsByPID[$0] == nil }
        for pid in deadPIDs {
            removeApp(pid)
        }
        for pid in observations.keys where appsByPID[pid] == nil {
            removeObservation(for: pid)
            snapshots[pid] = nil
        }

        let windowPIDs = layerZeroWindowPIDs()
        for app in appsByPID.values {
            let pid = app.processIdentifier
            let isRegular = app.activationPolicy == .regular
            let alreadyTracked = appOrder.contains(pid)
            let windowBacked = windowPIDs.contains(pid)
            let qualifies = windowBacked || (includeAllRegular && isRegular)
            guard qualifies else { continue }
            if observations[pid] == nil, !alreadyTracked {
                _ = ensureObservation(for: app)
            }
            if !alreadyTracked || snapshots[pid] == nil {
                refreshApp(pid)
            }
            if !appOrder.contains(pid) {
                appOrder.append(pid)
            }
        }
    }

    /// Steady-state timer tick: cheap discovery of new window-owning apps; full re-read only on
    /// every `safetySweepTicks`-th tick since AX notifications handle normal state changes.
    private func tick() {
        tickCount += 1
        if tickCount % safetySweepTicks == 0 {
            refreshTrackedApps()
        } else {
            discoverCandidates(includeAllRegular: false)
        }
        publishCurrent()
    }

    private func initialReconcile() {
        discoverCandidates(includeAllRegular: true)
        publishCurrent()
    }

    private func refreshTrackedApps() {
        guard active, ensureTrusted() else { return }
        let appsByPID = eligibleAppsByPID()
        for pid in appOrder where appsByPID[pid] != nil {
            refreshApp(pid)
        }
    }

    private func removeApp(_ pid: pid_t) {
        removeObservation(for: pid)
        snapshots[pid] = nil
        appOrder.removeAll { $0 == pid }
        pendingPIDs.remove(pid)
    }

    // MARK: AX observations

    private func ensureObservation(for app: NSRunningApplication) -> AppObservation? {
        let pid = app.processIdentifier
        if let existing = observations[pid] { return existing }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.4)
        var observerRef: AXObserver?
        guard AXObserverCreate(pid, minimizedWindowAXCallback, &observerRef) == .success,
              let observer = observerRef else {
            return nil
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // App-level registration receives minimize/deminiaturize for every window of the app.
        let notifications: [String] = [
            kAXWindowMiniaturizedNotification as String,
            kAXWindowDeminiaturizedNotification as String
        ]
        for notification in notifications {
            _ = AXObserverAddNotification(observer, appElement, notification as CFString, refcon)
        }
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        let observation = AppObservation(pid: pid, appElement: appElement, observer: observer)
        observations[pid] = observation
        return observation
    }

    private func removeObservation(for pid: pid_t) {
        guard let observation = observations.removeValue(forKey: pid) else { return }
        let source = AXObserverGetRunLoopSource(observation.observer)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func teardownObservations() {
        for observation in observations.values {
            let source = AXObserverGetRunLoopSource(observation.observer)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        observations.removeAll()
    }

    // MARK: AX reads

    private func refreshApp(_ pid: pid_t) {
        let appElement = observations[pid]?.appElement ?? AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.4)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement] else {
            // Keep the previous snapshot on a transient failure; for a first read record an empty
            // snapshot so a hung app is not re-queried every tick (the safety sweep retries).
            if snapshots[pid] == nil {
                snapshots[pid] = []
            }
            return
        }
        let app = NSRunningApplication(processIdentifier: pid)
        let bundleID = app?.bundleIdentifier ?? ""
        let appName = app?.localizedName ?? bundleID
        var candidates: [MinimizedWindowCandidate<AXUIElement>] = []
        for window in axWindows {
            guard boolAttribute(window, kAXMinimizedAttribute as CFString) == true else { continue }
            let title = stringAttribute(window, kAXTitleAttribute as CFString) ?? ""
            candidates.append(MinimizedWindowCandidate(
                element: window,
                pid: pid,
                bundleID: bundleID,
                appName: appName,
                title: title
            ))
        }
        snapshots[pid] = candidates
    }

    private func publishCurrent() {
        var ordered: [MinimizedWindowCandidate<AXUIElement>] = []
        for pid in appOrder {
            if let list = snapshots[pid] {
                ordered.append(contentsOf: list)
            }
        }
        let entries = tracker.update(ordered) { CFEqual($0, $1) }
        publish(entries)
    }

    private func publish(_ entries: [MinimizedWindowEntry]) {
        guard entries != lastPublished else { return }
        lastPublished = entries
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(entries)
        }
    }

    private func rawAttribute(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value
    }

    private func boolAttribute(_ element: AXUIElement, _ attribute: CFString) -> Bool? {
        (rawAttribute(element, attribute) as? NSNumber)?.boolValue
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        rawAttribute(element, attribute) as? String
    }

    // MARK: AX callbacks

    fileprivate func receiveAXNotification(element: AXUIElement, notification: String) {
        var pid: pid_t = 0
        _ = AXUIElementGetPid(element, &pid)
        queue.async { [weak self] in
            guard let self, self.active, pid > 0 else { return }
            guard self.ensureTrusted() else { return }
            self.pendingPIDs.insert(pid)
            self.schedulePendingRefresh()
        }
    }

    private func schedulePendingRefresh() {
        guard active, !pendingRefreshScheduled else { return }
        pendingRefreshScheduled = true
        queue.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            guard let self else { return }
            self.pendingRefreshScheduled = false
            guard self.active, self.ensureTrusted() else { return }
            let pids = self.pendingPIDs
            self.pendingPIDs.removeAll()
            for pid in pids {
                if self.observations[pid] == nil, let app = NSRunningApplication(processIdentifier: pid) {
                    _ = self.ensureObservation(for: app)
                }
                self.refreshApp(pid)
                if !self.appOrder.contains(pid) {
                    self.appOrder.append(pid)
                }
            }
            self.publishCurrent()
        }
    }
}

// MARK: - AX observer callback

private let minimizedWindowAXCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let monitor = Unmanaged<MinimizedWindowMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.receiveAXNotification(element: element, notification: notification as String)
}
