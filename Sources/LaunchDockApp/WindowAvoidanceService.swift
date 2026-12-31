import Foundation
import AppKit
import ApplicationServices
import LaunchDockCore

/// Moves / shrinks other apps' standard windows out of the full edge bands reserved by
/// LaunchDock, approximating the workspace reservation the system Dock performs.
///
/// Everything here goes through public Accessibility (AX) APIs and degrades to a no-op when
/// Accessibility is not granted. All AX work runs on a private serial queue; AX observer callbacks
/// and workspace notifications are forwarded onto that queue.
final class WindowAvoidanceService {
    private struct TrackedWindow {
        let element: AXUIElement
        let key: Int64
    }

    private final class AppObservation {
        let pid: pid_t
        let bundleID: String
        let appElement: AXUIElement
        let observer: AXObserver
        var windows: [TrackedWindow] = []

        init(pid: pid_t, bundleID: String, appElement: AXUIElement, observer: AXObserver) {
            self.pid = pid
            self.bundleID = bundleID
            self.appElement = appElement
            self.observer = observer
        }
    }

    private let logger: AppLogger
    private let engine = WindowAvoidanceEngine()
    private let queue = DispatchQueue(label: "com.launchdock.window-avoidance", qos: .userInitiated)

    // State owned by `queue`.
    private var screens: [ScreenGeometry] = []
    private var bandsByDisplay: [String: [ReservedBand]] = [:]
    private var fullscreenDisplays: Set<String> = []
    private var primaryHeight: CGFloat = 0
    private var active = false
    private var observations: [pid_t: AppObservation] = [:]
    private var nextWindowKey: Int64 = 1
    private var lastLogTimes: [Int64: TimeInterval] = [:]
    private var loggedRejections: Set<Int64> = []
    private var lastAppliedDisplays: [WindowAvoidanceDisplay] = []

    // Hooks are owned by the main thread.
    private var hooksInstalled = false
    private var scanTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var dragMonitor: Any?
    private let dragTracker = DragSessionTracker()

    init(logger: AppLogger) {
        self.logger = logger
    }

    // MARK: Public API (main thread)

    /// Called from layout/config/trust changes. Cheap; work is forwarded to the AX queue.
    func update(
        screens: [ScreenGeometry],
        bandsByDisplay: [String: [ReservedBand]],
        fullscreenDisplays: Set<String>,
        enabled: Bool,
        trusted: Bool
    ) {
        let hasBands = screens.contains { screen in
            !fullscreenDisplays.contains(screen.uuid) && !(bandsByDisplay[screen.uuid] ?? []).isEmpty
        }
        let shouldRun = enabled && trusted && hasBands
        if shouldRun != hooksInstalled {
            hooksInstalled = shouldRun
            if shouldRun {
                installHooks()
            } else {
                removeHooks()
            }
        }
        queue.async { [weak self] in
            self?.applyUpdate(
                screens: screens,
                bandsByDisplay: bandsByDisplay,
                fullscreenDisplays: fullscreenDisplays,
                activeNow: shouldRun
            )
        }
    }

    /// Tears down observers and timers. Safe to call when inactive.
    func shutdown() {
        hooksInstalled = false
        removeHooks()
        queue.sync {
            self.teardownObservations()
            self.engine.reset()
            self.lastAppliedDisplays = []
            if self.active {
                self.active = false
                self.logger.log("window_avoidance_stopped", ["role": "launcher", "reason": "shutdown"])
            }
        }
    }

    // MARK: Main-thread hooks

    private func installHooks() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.queue.async {
                    guard self.active else { return }
                    if name == NSWorkspace.didTerminateApplicationNotification {
                        if let app {
                            self.removeObservation(for: app.processIdentifier)
                        } else {
                            self.pruneDeadApps()
                        }
                    } else {
                        self.queue.asyncAfter(deadline: .now() + 0.15) {
                            guard self.active else { return }
                            self.reconcileAppLaunch()
                        }
                    }
                }
            }
            workspaceObservers.append(token)
        }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard self.active else { return }
                self.reconcileAll(reason: "timer")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
        // Track real left-button drags system-wide. The session stays valid briefly after the
        // last drag event so AX callbacks and the periodic scan that run slightly after release
        // still see the same drag instead of racing the release.
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown {
                self.dragTracker.noteMouseDown()
                return
            }
            self.dragTracker.noteDrag(
                pid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                pointer: CGEvent(source: nil)?.location,
                now: ProcessInfo.processInfo.systemUptime
            )
        }
    }

    private func removeHooks() {
        if let timer = scanTimer {
            timer.invalidate()
            scanTimer = nil
        }
        if let monitor = dragMonitor {
            NSEvent.removeMonitor(monitor)
            dragMonitor = nil
        }
        dragTracker.reset()
        if !workspaceObservers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for token in workspaceObservers {
                center.removeObserver(token)
            }
            workspaceObservers.removeAll()
        }
    }

    /// True when the live drag session (global left-drag events, with a short grace period)
    /// belongs to this window: once the drag's window is locked, only that key matches.
    private func isUserDragging(key: Int64, pid: pid_t, cgFrame: CGRect) -> Bool {
        dragTracker.snapshot().isDragging(
            windowKey: key,
            windowPid: pid,
            windowFrameCG: cgFrame,
            now: ProcessInfo.processInfo.systemUptime
        )
    }

    // MARK: Queue-side state updates

    private func applyUpdate(
        screens: [ScreenGeometry],
        bandsByDisplay: [String: [ReservedBand]],
        fullscreenDisplays: Set<String>,
        activeNow: Bool
    ) {
        self.screens = screens
        self.bandsByDisplay = bandsByDisplay
        self.fullscreenDisplays = fullscreenDisplays
        self.primaryHeight = primaryScreenHeight(from: screens)

        let displays = makeEngineDisplays()
        let displaysChanged = displays != lastAppliedDisplays
        if displaysChanged {
            engine.updateDisplays(displays)
            lastAppliedDisplays = displays
            loggedRejections.removeAll()
        }

        if activeNow != active {
            active = activeNow
            if active {
                logger.log("window_avoidance_started", [
                    "role": "launcher",
                    "displays_with_bands": displays.filter { !$0.bands.isEmpty }.count,
                    "bands": displays.reduce(0) { $0 + $1.bands.count }
                ])
            } else {
                teardownObservations()
                engine.reset()
                logger.log("window_avoidance_stopped", ["role": "launcher", "reason": "disabled_or_untrusted"])
            }
        }
        guard active else { return }
        if displaysChanged {
            // Reservation changed (dock edge/size/display/fullscreen): reconcile immediately
            // instead of waiting for the 1.5s scan (which might even be the only trigger).
            reconcileAll(reason: "bands_changed")
        } else if observations.isEmpty {
            reconcileAll(reason: "start")
        }
    }

    private func makeEngineDisplays() -> [WindowAvoidanceDisplay] {
        // Keep every screen in the list, even those without bands (fullscreen Spaces or screens
        // with no LaunchDock). A window that mostly sits on an unreserved screen but slightly
        // overlaps a reserved one must be attributed to the unreserved screen and left alone.
        screens.map { screen in
            let fullscreen = fullscreenDisplays.contains(screen.uuid)
            return WindowAvoidanceDisplay(
                displayUUID: screen.uuid,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                bands: fullscreen ? [] : (bandsByDisplay[screen.uuid] ?? [])
            )
        }
    }

    private func primaryScreenHeight(from screens: [ScreenGeometry]) -> CGFloat {
        if let primary = screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.maxY
        }
        return screens.first?.frame.maxY ?? NSScreen.screens.first?.frame.maxY ?? 0
    }

    // MARK: Observations

    private func installableApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && app.processIdentifier != getpid()
        }
    }

    private func ensureObservation(for app: NSRunningApplication) -> AppObservation? {
        let pid = app.processIdentifier
        if let existing = observations[pid] { return existing }
        let appElement = AXUIElementCreateApplication(pid)
        var observerRef: AXObserver?
        let result = AXObserverCreate(pid, windowAvoidanceAXCallback, &observerRef)
        guard result == .success, let observer = observerRef else { return nil }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // App-level notification lets us pick up new windows immediately.
        _ = AXObserverAddNotification(observer, appElement, kAXWindowCreatedNotification as CFString, refcon)
        _ = AXObserverAddNotification(observer, appElement, kAXFocusedWindowChangedNotification as CFString, refcon)
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        let observation = AppObservation(
            pid: pid,
            bundleID: app.bundleIdentifier ?? "",
            appElement: appElement,
            observer: observer
        )
        observations[pid] = observation
        return observation
    }

    private func removeObservation(for pid: pid_t) {
        guard let observation = observations.removeValue(forKey: pid) else { return }
        for tracked in observation.windows {
            engine.forget(tracked.key)
            lastLogTimes[tracked.key] = nil
            loggedRejections.remove(tracked.key)
        }
        removeObserverSource(observation.observer)
    }

    private func removeObserverSource(_ observer: AXObserver) {
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func teardownObservations() {
        for observation in observations.values {
            removeObserverSource(observation.observer)
        }
        observations.removeAll()
        lastLogTimes.removeAll()
        loggedRejections.removeAll()
        engine.reset()
    }

    private func pruneDeadApps() {
        let livePids = Set(installableApps().map(\.processIdentifier))
        for pid in observations.keys where !livePids.contains(pid) {
            removeObservation(for: pid)
        }
    }

    private func reconcileAppLaunch() {
        guard active else { return }
        var liveKeys = Set<Int64>()
        for app in installableApps() {
            // Only enforce windows of newly launched apps without touching established ones.
            if observations[app.processIdentifier] == nil {
                if let observation = ensureObservation(for: app) {
                    let states = refreshWindows(for: observation)
                    for state in states { liveKeys.insert(state.key) }
                    apply(engine.evaluate(states, reason: "app_launched"))
                }
            } else if let observation = observations[app.processIdentifier] {
                // Keep tracking list fresh without moving compliant windows unnecessarily.
                _ = refreshWindows(for: observation)
            }
        }
        if !observations.isEmpty {
            for observation in observations.values {
                for tracked in observation.windows { liveKeys.insert(tracked.key) }
            }
        }
        engine.retain(keys: liveKeys)
    }

    /// Reads AX windows for one app, updates tracked window records/keys and returns eligible
    /// window states. New windows get moved/resized notifications registered.
    private func refreshWindows(for observation: AppObservation) -> [WindowAvoidanceWindowState] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(observation.appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement] else {
            // Some apps expose no windows momentarily; keep existing observations until next scan.
            return []
        }
        var states: [WindowAvoidanceWindowState] = []
        var kept: [TrackedWindow] = []

        for window in axWindows {
            guard isEligibleStandardWindow(window) else {
                if let existing = observation.windows.first(where: { CFEqual($0.element, window) }) {
                    engine.forget(existing.key)
                    lastLogTimes[existing.key] = nil
                    loggedRejections.remove(existing.key)
                }
                continue
            }
            guard let cgFrame = frameCG(of: window), cgFrame.width > 1, cgFrame.height > 1 else { continue }
            let appKitFrame = appKitRect(fromCG: cgFrame)

            let tracked: TrackedWindow
            if let existing = observation.windows.first(where: { CFEqual($0.element, window) }) {
                tracked = existing
            } else {
                tracked = TrackedWindow(element: window, key: nextWindowKey)
                nextWindowKey += 1
                let refcon = Unmanaged.passUnretained(self).toOpaque()
                _ = AXObserverAddNotification(observation.observer, window, kAXWindowMovedNotification as CFString, refcon)
                _ = AXObserverAddNotification(observation.observer, window, kAXWindowResizedNotification as CFString, refcon)
                observation.windows.append(tracked)
            }
            kept.append(tracked)
            states.append(WindowAvoidanceWindowState(
                key: tracked.key,
                pid: observation.pid,
                bundleID: observation.bundleID,
                frame: appKitFrame,
                isEligible: true,
                isUserDragging: isUserDragging(key: tracked.key, pid: observation.pid, cgFrame: cgFrame)
            ))
        }

        // Release state for windows that no longer exist / became ineligible.
        let keptKeys = Set(kept.map(\.key))
        for existing in observation.windows where !keptKeys.contains(existing.key) {
            engine.forget(existing.key)
            lastLogTimes[existing.key] = nil
            loggedRejections.remove(existing.key)
        }
        observation.windows = kept
        return states
    }

    // MARK: Reconciliation

    private func deactivateForRevokedPermission() {
        guard active else { return }
        active = false
        teardownObservations()
        logger.log("window_avoidance_stopped", ["role": "launcher", "reason": "permission_revoked"])
    }

    /// Re-checks Accessibility trust on the AX queue. Queued work (observer callbacks, timers)
    /// may outlive a revocation that only the main-thread poll noticed.
    private func ensureTrusted() -> Bool {
        guard active else { return false }
        if AccessibilityPermission.isTrusted() { return true }
        deactivateForRevokedPermission()
        return false
    }

    private func reconcileAll(reason: String) {
        guard active, !screens.isEmpty else { return }
        guard ensureTrusted() else { return }
        var states: [WindowAvoidanceWindowState] = []
        var liveKeys = Set<Int64>()
        let running = installableApps()
        let livePids = Set(running.map(\.processIdentifier))
        for pid in observations.keys where !livePids.contains(pid) {
            removeObservation(for: pid)
        }
        for app in running {
            guard let observation = ensureObservation(for: app) else { continue }
            let appStates = refreshWindows(for: observation)
            states.append(contentsOf: appStates)
            for state in appStates { liveKeys.insert(state.key) }
        }
        engine.retain(keys: liveKeys)
        for key in lastLogTimes.keys where !liveKeys.contains(key) { lastLogTimes[key] = nil }
        for key in loggedRejections where !liveKeys.contains(key) { loggedRejections.remove(key) }
        apply(engine.evaluate(states, reason: reason))
    }

    private func reconcileApp(pid: pid_t, reason: String) {
        guard active, ensureTrusted(), let app = NSRunningApplication(processIdentifier: pid),
              app.activationPolicy == .regular, pid != getpid() else { return }
        guard let observation = ensureObservation(for: app) else { return }
        let states = refreshWindows(for: observation)
        apply(engine.evaluate(states, reason: reason))
    }

    private func apply(_ adjustments: [WindowAvoidanceAdjustment]) {
        guard !adjustments.isEmpty, active, ensureTrusted() else { return }
        for adjustment in adjustments where active {
            execute(adjustment)
        }
    }

    // MARK: AX callbacks

    fileprivate func receiveAXNotification(element: AXUIElement, notification: String) {
        queue.async { [weak self] in
            guard let self, self.active, self.ensureTrusted() else { return }
            var pid: pid_t = 0
            _ = AXUIElementGetPid(element, &pid)
            if notification == (kAXWindowCreatedNotification as String)
                || notification == (kAXFocusedWindowChangedNotification as String) {
                if pid > 0 {
                    self.reconcileApp(pid: pid, reason: notification == (kAXWindowCreatedNotification as String) ? "window_created" : "focus_changed")
                }
                return
            }
            let reason = notification == (kAXWindowResizedNotification as String) ? "resized" : "moved"
            if let observation = self.observations[pid] {
                if let tracked = observation.windows.first(where: { CFEqual($0.element, element) }) {
                    self.process(tracked: tracked, observation: observation, reason: reason)
                } else {
                    self.reconcileApp(pid: pid, reason: "untracked_window_event")
                }
            } else if pid > 0 {
                self.reconcileApp(pid: pid, reason: "untracked_app_event")
            }
        }
    }

    private func process(tracked: TrackedWindow, observation: AppObservation, reason: String) {
        guard active else { return }
        guard isEligibleStandardWindow(tracked.element), let cgFrame = frameCG(of: tracked.element) else {
            engine.forget(tracked.key)
            return
        }
        let appKitFrame = appKitRect(fromCG: cgFrame)
        let dragging = isUserDragging(key: tracked.key, pid: observation.pid, cgFrame: cgFrame)
        if dragging {
            // Lock the live drag session to this exact window so an overlapping sibling window
            // of the same app cannot match by geometry on later callbacks or timer scans.
            dragTracker.lock(key: tracked.key)
        }
        let state = WindowAvoidanceWindowState(
            key: tracked.key,
            pid: observation.pid,
            bundleID: observation.bundleID,
            frame: appKitFrame,
            isEligible: true,
            isUserDragging: dragging
        )
        let adjustments = engine.evaluate([state], reason: reason)
        for adjustment in adjustments where active {
            execute(adjustment)
        }
        if adjustments.isEmpty, engine.isRejected(tracked.key), !loggedRejections.contains(tracked.key) {
            loggedRejections.insert(tracked.key)
            logger.log("window_avoidance_rejected", [
                "role": "launcher",
                "pid": Int(observation.pid),
                "bundle_id": observation.bundleID,
                "reason": reason,
                "observed_frame_appkit": rectArray(appKitFrame)
            ])
        }
    }

    // MARK: AX writes + read-back

    /// Delay before reading back an AX write: apps often apply size and origin asynchronously,
    /// so an immediate read-back observes an intermediate frame.
    private static let settleDelay: TimeInterval = 0.15

    private struct WriteResult {
        var wroteSize = false
        var wroteOrigin = false
    }

    private func performWrite(targetFrameAppKit: CGRect, to element: AXUIElement) -> WriteResult {
        guard let currentCG = frameCG(of: element) else { return WriteResult() }
        let targetCG = cgRect(fromAppKit: targetFrameAppKit)
        var result = WriteResult()
        let sizeChanged = abs(currentCG.width - targetCG.width) > 0.25
            || abs(currentCG.height - targetCG.height) > 0.25
        let originChanged = abs(currentCG.minX - targetCG.minX) > 0.25
            || abs(currentCG.minY - targetCG.minY) > 0.25
        if sizeChanged {
            var size = CGSize(width: targetCG.width, height: targetCG.height)
            if let value = AXValueCreate(.cgSize, &size) {
                result.wroteSize = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
            }
        }
        if originChanged {
            var origin = CGPoint(x: targetCG.minX, y: targetCG.minY)
            if let value = AXValueCreate(.cgPoint, &origin) {
                result.wroteOrigin = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
            }
        }
        return result
    }

    private func execute(
        _ adjustment: WindowAvoidanceAdjustment,
        attempt: Int = 0,
        written: WriteResult = WriteResult()
    ) {
        guard active, ensureTrusted() else {
            engine.confirm(key: adjustment.key, actualFrame: adjustment.oldFrame)
            return
        }
        guard let observation = observations[adjustment.pid],
              let tracked = observation.windows.first(where: { $0.key == adjustment.key }),
              frameCG(of: tracked.element) != nil else {
            engine.forget(adjustment.key)
            return
        }
        var writes = written
        let result = performWrite(targetFrameAppKit: adjustment.newFrame, to: tracked.element)
        writes.wroteSize = writes.wroteSize || result.wroteSize
        writes.wroteOrigin = writes.wroteOrigin || result.wroteOrigin
        queue.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            self?.settle(adjustment, attempt: attempt, written: writes)
        }
    }

    private func settle(_ adjustment: WindowAvoidanceAdjustment, attempt: Int, written: WriteResult) {
        guard engine.isPending(key: adjustment.key, target: adjustment.newFrame) else { return }
        guard active, ensureTrusted() else {
            engine.confirm(key: adjustment.key, actualFrame: adjustment.oldFrame)
            return
        }
        guard let observation = observations[adjustment.pid],
              let tracked = observation.windows.first(where: { $0.key == adjustment.key }),
              let currentCG = frameCG(of: tracked.element) else {
            engine.forget(adjustment.key)
            return
        }
        let actual = appKitRect(fromCG: currentCG)
        if framesApproxEqual(actual, adjustment.newFrame, tolerance: 1.5) {
            engine.confirm(key: adjustment.key, actualFrame: actual)
            logAdjustment(adjustment, actual: actual, written: written, attempts: attempt + 1)
            return
        }
        // Keep retrying the SAME target while the window sits in an intermediate state between
        // the observed frame and the target. A frame that moved elsewhere belongs to the app or
        // the user; report it rather than snapping back to a stale target.
        let partial = isBetween(actual: actual, old: adjustment.oldFrame, target: adjustment.newFrame)
        if partial, attempt + 1 < WindowAvoidanceEngine.maxAttempts {
            execute(adjustment, attempt: attempt + 1, written: written)
            return
        }
        engine.confirm(key: adjustment.key, actualFrame: actual)
        logAdjustment(adjustment, actual: actual, written: written, attempts: attempt + 1)
        if engine.isRejected(adjustment.key), !loggedRejections.contains(adjustment.key) {
            loggedRejections.insert(adjustment.key)
            logger.log("window_avoidance_rejected", [
                "role": "launcher",
                "pid": Int(adjustment.pid),
                "bundle_id": adjustment.bundleID,
                "reason": adjustment.reason,
                "target_frame_appkit": rectArray(adjustment.newFrame),
                "actual_frame_appkit": rectArray(actual)
            ])
        }
    }

    private func framesApproxEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    /// True when every component of `actual` stays between `old` and `target` (with slop), i.e.
    /// the window is partially through our correction rather than moved elsewhere.
    private func isBetween(actual: CGRect, old: CGRect, target: CGRect) -> Bool {
        func within(_ value: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Bool {
            value >= min(a, b) - 2 && value <= max(a, b) + 2
        }
        return within(actual.minX, old.minX, target.minX)
            && within(actual.width, old.width, target.width)
            && within(actual.minY, old.minY, target.minY)
            && within(actual.height, old.height, target.height)
    }

    private func logAdjustment(
        _ adjustment: WindowAvoidanceAdjustment,
        actual: CGRect,
        written: WriteResult,
        attempts: Int
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (lastLogTimes[adjustment.key] ?? 0) > 0.12 else { return }
        lastLogTimes[adjustment.key] = now
        logger.log("window_avoidance_adjusted", [
            "role": "launcher",
            "pid": Int(adjustment.pid),
            "bundle_id": adjustment.bundleID,
            "display_uuid": adjustment.displayUUID,
            "reason": adjustment.reason,
            "old_frame_appkit": rectArray(adjustment.oldFrame),
            "target_frame_appkit": rectArray(adjustment.newFrame),
            "actual_frame_appkit": rectArray(actual),
            "size_write_ok": written.wroteSize,
            "origin_write_ok": written.wroteOrigin,
            "write_attempts": attempts
        ])
    }

    // MARK: AX helpers

    private func isEligibleStandardWindow(_ window: AXUIElement) -> Bool {
        guard stringAttribute(window, kAXRoleAttribute as CFString) == "AXWindow" else { return false }
        let subrole = stringAttribute(window, kAXSubroleAttribute as CFString)
        guard subrole == (kAXStandardWindowSubrole as String) || subrole == nil || subrole == "" else { return false }
        if let minimized = (rawAttribute(window, kAXMinimizedAttribute as CFString) as? NSNumber)?.boolValue, minimized {
            return false
        }
        return true
    }

    private func frameCG(of element: AXUIElement) -> CGRect? {
        guard let position = pointAttribute(element, kAXPositionAttribute as CFString),
              let size = sizeAttribute(element, kAXSizeAttribute as CFString),
              size.width > 0, size.height > 0 else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    private func pointAttribute(_ element: AXUIElement, _ attribute: CFString) -> CGPoint? {
        guard let raw = rawAttribute(element, attribute) else { return nil }
        let value = unsafeBitCast(raw, to: AXValue.self)
        guard AXValueGetType(value) == .cgPoint else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func sizeAttribute(_ element: AXUIElement, _ attribute: CFString) -> CGSize? {
        guard let raw = rawAttribute(element, attribute) else { return nil }
        let value = unsafeBitCast(raw, to: AXValue.self)
        guard AXValueGetType(value) == .cgSize else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value, .cgSize, &size) else { return nil }
        return size
    }

    private func rawAttribute(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        rawAttribute(element, attribute) as? String
    }

    // MARK: Coordinates

    /// AX (CG) coordinates have the origin at the top-left of the primary display, y downwards;
    /// the planner works in AppKit global coordinates (origin bottom-left of the primary display).
    private func appKitRect(fromCG rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private func cgRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: - Drag session tracker

/// Thread-safe store for the latest real left-button drag (updated on the main thread from the
/// global mouse monitor, read on the AX queue).
private final class DragSessionTracker {
    private let lock = NSLock()
    private var session = WindowDragSession(pid: nil, pointerCG: .zero, lastDragTime: 0)

    /// A new press begins a new gesture: the window locked by the previous drag no longer applies.
    func noteMouseDown() {
        lock.lock()
        defer { lock.unlock() }
        session.lockedKey = nil
    }

    func noteDrag(pid: pid_t?, pointer: CGPoint?, now: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        if let pid { session.pid = pid }
        if let pointer { session.pointerCG = pointer }
        session.lastDragTime = now
    }

    func lock(key: Int64) {
        lock.lock()
        defer { lock.unlock() }
        if session.lockedKey == nil { session.lockedKey = key }
    }

    func snapshot() -> WindowDragSession {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        session = WindowDragSession(pid: nil, pointerCG: .zero, lastDragTime: 0)
    }
}

// MARK: - AX observer callback

private let windowAvoidanceAXCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let service = Unmanaged<WindowAvoidanceService>.fromOpaque(refcon).takeUnretainedValue()
    service.receiveAXNotification(element: element, notification: notification as String)
}
