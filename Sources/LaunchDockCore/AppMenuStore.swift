import Foundation
import Combine
import ApplicationServices

/// Published snapshot of one running application's menu bar.
public struct AppMenuSnapshot: Equatable, Sendable {
    public let menus: [AppMenuNode]
    public let readAt: Date

    public init(menus: [AppMenuNode], readAt: Date) {
        self.menus = menus
        self.readAt = readAt
    }
}

/// State the context-menu submenu renders for one application.
public enum AppMenuState: Equatable {
    case loading
    case ready([AppMenuNode])
    case unavailable
}

public struct AppMenuStoreConfiguration: Sendable {
    /// Minimum time between on-demand refreshes of the same application's menu bar.
    public var refreshInterval: TimeInterval
    /// Delays used when an application launches or LaunchDock starts: some apps (Electron,
    /// Chromium) install their main menu shortly after launch, so an early read can be empty.
    public var launchRetryDelays: [TimeInterval]
    /// Accessibility messaging timeout for background reads and presses.
    public var readTimeout: Float

    public init(
        refreshInterval: TimeInterval = 2.0,
        launchRetryDelays: [TimeInterval] = [0, 0.5, 1.5, 4.0],
        readTimeout: Float = 0.6
    ) {
        self.refreshInterval = refreshInterval
        self.launchRetryDelays = launchRetryDelays
        self.readTimeout = readTimeout
    }
}

/// Caches running applications' Accessibility menu bars and keeps them fresh in the background.
///
/// Reads are never performed on the main thread: callers schedule work (`prefetch` on launch /
/// activation, `requestRefresh` when a menu starts tracking) and the store publishes value
/// snapshots on the main thread for SwiftUI to render. Concurrent requests are coalesced, stale
/// snapshots are served immediately while a refresh runs, and late results from terminated apps
/// or revoked permissions are discarded.
public final class AppMenuStore: ObservableObject {
    public typealias Reader = (_ pid: pid_t, _ timeout: Float) -> AppMenuReadResult?
    public typealias Presser = (_ element: AXUIElement, _ timeout: Float) -> Bool
    public typealias Scheduler = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void
    public typealias Log = (_ event: String, _ fields: [String: Any]) -> Void

    @Published public private(set) var snapshots: [String: AppMenuSnapshot] = [:]
    @Published public private(set) var unavailableBundleIDs: Set<String> = []

    private struct CacheEntry {
        var pid: pid_t
        var menus: [AppMenuNode]
        var elements: [String: AXUIElement]
        var readAt: Date
    }

    private struct InFlight {
        let pid: pid_t
        let generation: Int
    }

    private struct Attempt {
        let pid: pid_t
        let at: Date
    }

    private let configuration: AppMenuStoreConfiguration
    private let now: () -> Date
    private let reader: Reader
    private let presser: Presser
    private let schedule: Scheduler
    private let isTrusted: () -> Bool
    private let log: Log

    private let lock = NSLock()
    private var entries: [String: CacheEntry] = [:]
    private var failed: Set<String> = []
    private var lastAttemptAt: [String: Attempt] = [:]
    private var inFlight: [String: InFlight] = [:]
    private var retryChains: [String: Int] = [:]
    private var generations: [String: Int] = [:]
    private var epoch = 0

    public init(
        configuration: AppMenuStoreConfiguration = AppMenuStoreConfiguration(),
        now: @escaping () -> Date = Date.init,
        reader: @escaping Reader = { AppMenuReader.read(pid: $0, timeout: $1) },
        presser: @escaping Presser = { AppMenuReader.press(element: $0, timeout: $1) },
        schedule: Scheduler? = nil,
        isTrusted: @escaping () -> Bool = { AccessibilityPermission.isTrusted() },
        log: @escaping Log = { _, _ in }
    ) {
        self.configuration = configuration
        self.now = now
        self.reader = reader
        self.presser = presser
        self.isTrusted = isTrusted
        self.log = log
        if let schedule {
            self.schedule = schedule
        } else {
            let queue = DispatchQueue(label: "com.launchdock.app-menus", qos: .utility)
            self.schedule = { delay, work in
                if delay > 0 {
                    queue.asyncAfter(deadline: .now() + delay, execute: work)
                } else {
                    queue.async(execute: work)
                }
            }
        }
    }

    // MARK: Public state

    /// Main-thread state for SwiftUI views; reading the `@Published` properties registers
    /// observation so an open context menu updates when a background read completes.
    public func state(for bundleID: String) -> AppMenuState {
        if let snapshot = snapshots[bundleID] { return .ready(snapshot.menus) }
        if unavailableBundleIDs.contains(bundleID) { return .unavailable }
        return .loading
    }

    public func snapshot(for bundleID: String) -> AppMenuSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return entries[bundleID].map { AppMenuSnapshot(menus: $0.menus, readAt: $0.readAt) }
    }

    // MARK: Scheduling

    /// Called when an application launches (or LaunchDock starts with running apps). Schedules a
    /// retry chain because menus may be installed shortly after launch; once a snapshot exists,
    /// later calls just request a stale refresh.
    public func prefetch(bundleID: String, pid: pid_t) {
        guard isTrusted() else { return }
        var chainGeneration: Int?
        var startChain = false
        lock.lock()
        dropStaleEntryLocked(bundleID: bundleID, pid: pid)
        let generation = generations[bundleID, default: 0]
        let hasSnapshot = entries[bundleID]?.pid == pid
        if !hasSnapshot, retryChains[bundleID] != generation {
            retryChains[bundleID] = generation
            chainGeneration = generation
            startChain = true
        }
        lock.unlock()

        if startChain, let chainGeneration {
            scheduleRetryChain(bundleID: bundleID, pid: pid, generation: chainGeneration)
        } else {
            _ = scheduleRefresh(bundleID: bundleID, pid: pid, minInterval: configuration.refreshInterval)
        }
    }

    /// Called when a menu starts tracking or an app becomes active. Schedules a background
    /// refresh only when the snapshot is missing, belongs to another process, or is stale;
    /// requests within `refreshInterval` are coalesced.
    public func requestRefresh(bundleID: String, pid: pid_t) {
        guard isTrusted() else { return }
        lock.lock()
        dropStaleEntryLocked(bundleID: bundleID, pid: pid)
        lock.unlock()
        _ = scheduleRefresh(bundleID: bundleID, pid: pid, minInterval: configuration.refreshInterval)
    }

    /// Invalidates every snapshot and every scheduled read (Accessibility was revoked).
    public func invalidateAll() {
        lock.lock()
        epoch += 1
        entries.removeAll()
        failed.removeAll()
        lastAttemptAt.removeAll()
        inFlight.removeAll()
        retryChains.removeAll()
        lock.unlock()
        publish()
    }

    /// Drops one application's snapshot and invalidates its scheduled work (app terminated).
    public func forget(bundleID: String) {
        lock.lock()
        let hadPublishedState = entries[bundleID] != nil || failed.contains(bundleID)
        _ = bumpGenerationLocked(bundleID)
        entries.removeValue(forKey: bundleID)
        failed.remove(bundleID)
        lastAttemptAt.removeValue(forKey: bundleID)
        inFlight.removeValue(forKey: bundleID)
        retryChains.removeValue(forKey: bundleID)
        lock.unlock()
        if hadPublishedState { publish() }
    }

    // MARK: Pressing

    /// Presses one menu item in the target application. The cached AX element is used first;
    /// when it is missing or stale, a fresh tree is read and the item is resolved by id and
    /// title. `completion` runs on the scheduler queue.
    public func press(
        bundleID: String,
        nodeID: String,
        expectedTitle: String,
        completion: ((Bool) -> Void)? = nil
    ) {
        schedule(0) { [weak self] in
            guard let self else {
                completion?(false)
                return
            }
            let succeeded = self.performPress(
                bundleID: bundleID,
                nodeID: nodeID,
                expectedTitle: expectedTitle
            )
            completion?(succeeded)
        }
    }

    public static func findLeaf(in menus: [AppMenuNode], nodeID: String, title: String) -> AppMenuNode? {
        var titleMatch: AppMenuNode?
        func visit(_ nodes: [AppMenuNode]) -> AppMenuNode? {
            for node in nodes {
                if case .submenu(let children) = node.kind {
                    if let hit = visit(children) { return hit }
                    continue
                }
                guard case .item = node.kind, node.title == title else { continue }
                if node.id == nodeID { return node }
                if titleMatch == nil { titleMatch = node }
            }
            return nil
        }
        if let exact = visit(menus) { return exact }
        return titleMatch
    }

    // MARK: Background work (scheduler queue)

    private func scheduleRetryChain(bundleID: String, pid: pid_t, generation: Int) {
        let delays = configuration.launchRetryDelays
        guard !delays.isEmpty else {
            lock.lock()
            if retryChains[bundleID] == generation {
                retryChains.removeValue(forKey: bundleID)
            }
            lock.unlock()
            return
        }
        let epoch = self.epoch
        for (index, delay) in delays.enumerated() {
            let isLast = index == delays.count - 1
            schedule(delay) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let valid = self.epoch == epoch && self.generations[bundleID, default: 0] == generation
                let hasSnapshot = self.entries[bundleID]?.pid == pid
                if isLast, self.retryChains[bundleID] == generation {
                    self.retryChains.removeValue(forKey: bundleID)
                }
                self.lock.unlock()
                guard valid, !hasSnapshot else { return }
                _ = self.scheduleRefresh(bundleID: bundleID, pid: pid, minInterval: 0)
            }
        }
    }

    @discardableResult
    private func scheduleRefresh(bundleID: String, pid: pid_t, minInterval: TimeInterval) -> Bool {
        guard isTrusted() else { return false }
        lock.lock()
        dropStaleEntryLocked(bundleID: bundleID, pid: pid)
        let generation = generations[bundleID, default: 0]
        if let active = inFlight[bundleID], active.pid == pid, active.generation == generation {
            lock.unlock()
            return false
        }
        let timestamp = now()
        if let last = lastAttemptAt[bundleID],
           last.pid == pid,
           timestamp.timeIntervalSince(last.at) < minInterval {
            lock.unlock()
            return false
        }
        inFlight[bundleID] = InFlight(pid: pid, generation: generation)
        lastAttemptAt[bundleID] = Attempt(pid: pid, at: timestamp)
        let epoch = self.epoch
        lock.unlock()

        schedule(0) { [weak self] in
            self?.performRefresh(bundleID: bundleID, pid: pid, generation: generation, epoch: epoch)
        }
        return true
    }

    private func performRefresh(bundleID: String, pid: pid_t, generation: Int, epoch: Int) {
        lock.lock()
        let stillValid = self.epoch == epoch && generations[bundleID, default: 0] == generation
        if !stillValid {
            clearInFlightLocked(bundleID: bundleID, pid: pid, generation: generation)
            lock.unlock()
            return
        }
        lock.unlock()

        guard isTrusted() else {
            lock.lock()
            clearInFlightLocked(bundleID: bundleID, pid: pid, generation: generation)
            lock.unlock()
            return
        }

        let startedAt = now()
        let result = reader(pid, configuration.readTimeout)
        let elapsed = now().timeIntervalSince(startedAt)

        var publishNeeded = false
        var loadedMenus: [AppMenuNode]?
        lock.lock()
        clearInFlightLocked(bundleID: bundleID, pid: pid, generation: generation)
        let validAfterRead = self.epoch == epoch && generations[bundleID, default: 0] == generation
        if validAfterRead {
            if let result, !result.menus.isEmpty {
                entries[bundleID] = CacheEntry(
                    pid: pid,
                    menus: result.menus,
                    elements: result.elements,
                    readAt: now()
                )
                failed.remove(bundleID)
                loadedMenus = result.menus
                publishNeeded = true
            } else if entries[bundleID]?.pid != pid {
                if failed.insert(bundleID).inserted {
                    publishNeeded = true
                }
            }
        }
        lock.unlock()

        guard validAfterRead else { return }
        if let loadedMenus {
            log("app_menu_snapshot_loaded", [
                "bundle_id": bundleID,
                "top_menus": loadedMenus.count,
                "items": Self.itemCount(loadedMenus),
                "duration_ms": Int(elapsed * 1000)
            ])
        } else {
            log("app_menu_snapshot_failed", [
                "bundle_id": bundleID,
                "duration_ms": Int(elapsed * 1000)
            ])
        }
        if publishNeeded { publish() }
    }

    private func performPress(bundleID: String, nodeID: String, expectedTitle: String) -> Bool {
        guard isTrusted() else {
            log("app_menu_press_failed", ["bundle_id": bundleID, "reason": "untrusted"])
            return false
        }
        lock.lock()
        let entry = entries[bundleID]
        let generation = generations[bundleID, default: 0]
        let epoch = self.epoch
        lock.unlock()
        guard let entry else {
            log("app_menu_press_failed", ["bundle_id": bundleID, "reason": "no_snapshot"])
            return false
        }

        if let element = entry.elements[nodeID], presser(element, configuration.readTimeout) {
            log("app_menu_pressed", ["bundle_id": bundleID, "source": "cache"])
            return true
        }

        // The cached element was missing or stale (the app rebuilt its menu): read a fresh tree
        // and locate the item by id, verifying the title, then fall back to matching by title.
        guard let fresh = reader(entry.pid, configuration.readTimeout) else {
            log("app_menu_press_failed", ["bundle_id": bundleID, "reason": "refresh_failed"])
            return false
        }
        guard let target = Self.findLeaf(in: fresh.menus, nodeID: nodeID, title: expectedTitle),
              let element = fresh.elements[target.id],
              presser(element, configuration.readTimeout) else {
            log("app_menu_press_failed", ["bundle_id": bundleID, "reason": "item_unavailable"])
            return false
        }

        lock.lock()
        if self.epoch == epoch,
           generations[bundleID, default: 0] == generation,
           entries[bundleID]?.pid == entry.pid {
            entries[bundleID] = CacheEntry(
                pid: entry.pid,
                menus: fresh.menus,
                elements: fresh.elements,
                readAt: now()
            )
        }
        lock.unlock()
        publish()
        log("app_menu_pressed", ["bundle_id": bundleID, "source": "fresh"])
        return true
    }

    // MARK: State helpers (lock held or main-thread publish)

    private func bumpGenerationLocked(_ bundleID: String) -> Int {
        let next = generations[bundleID, default: 0] + 1
        generations[bundleID] = next
        return next
    }

    private func dropStaleEntryLocked(bundleID: String, pid: pid_t) {
        if let active = inFlight[bundleID], active.pid != pid {
            inFlight.removeValue(forKey: bundleID)
        }
        guard let entry = entries[bundleID], entry.pid != pid else { return }
        entries.removeValue(forKey: bundleID)
        failed.remove(bundleID)
        lastAttemptAt.removeValue(forKey: bundleID)
        _ = bumpGenerationLocked(bundleID)
    }

    private func clearInFlightLocked(bundleID: String, pid: pid_t, generation: Int) {
        if let active = inFlight[bundleID], active.pid == pid, active.generation == generation {
            inFlight.removeValue(forKey: bundleID)
        }
    }

    private func publish() {
        lock.lock()
        let snapshotCopy = entries.mapValues { AppMenuSnapshot(menus: $0.menus, readAt: $0.readAt) }
        let failedCopy = failed
        lock.unlock()
        let apply = { [weak self] in
            guard let self else { return }
            if self.snapshots != snapshotCopy { self.snapshots = snapshotCopy }
            if self.unavailableBundleIDs != failedCopy { self.unavailableBundleIDs = failedCopy }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    private static func itemCount(_ nodes: [AppMenuNode]) -> Int {
        var count = 0
        for node in nodes {
            switch node.kind {
            case .separator:
                break
            case .item:
                count += 1
            case .submenu(let children):
                count += Self.itemCount(children)
            }
        }
        return count
    }
}
