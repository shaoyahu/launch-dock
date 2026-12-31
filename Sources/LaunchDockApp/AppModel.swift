import Foundation
import AppKit
import SwiftUI
import Combine
import LaunchDockCore

// MARK: - Drag payload

enum DragPayload {
    static let appPrefix = "launchdock-app:"
    static let folderPrefix = "launchdock-folder:"
    static let trashToken = "launchdock-trash"

    static func trash() -> String { trashToken }

    static func isTrash(_ payload: String) -> Bool { payload == trashToken }

    static func app(_ bundleID: String, sourceFolder: UUID? = nil) -> String {
        "\(appPrefix)\(bundleID):\(sourceFolder?.uuidString ?? "-")"
    }

    static func parseApp(_ payload: String) -> (appID: String, sourceFolder: UUID?)? {
        guard payload.hasPrefix(appPrefix) else { return nil }
        let rest = String(payload.dropFirst(appPrefix.count))
        guard let range = rest.range(of: ":", options: .backwards) else {
            return (rest, nil)
        }
        let bundleID = String(rest[..<range.lowerBound])
        let folder = String(rest[range.upperBound...])
        guard !bundleID.isEmpty else { return nil }
        return (bundleID, UUID(uuidString: folder))
    }

    static func folder(_ id: UUID) -> String {
        "\(folderPrefix)\(id.uuidString)"
    }

    static func parseFolder(_ payload: String) -> UUID? {
        guard payload.hasPrefix(folderPrefix) else { return nil }
        return UUID(uuidString: String(payload.dropFirst(folderPrefix.count)))
    }
}

enum CopyDockResult: Equatable {
    case success
    case conflict
    case sourceMissing
    case invalid
}

// MARK: - App model

final class AppModel: ObservableObject {
    @Published var config: ConfigDocument
    @Published var displays: [ScreenGeometry] = []
    @Published var runningBundleIDs: Set<String> = []
    /// Snapshot of every running application used by each dock's transient strip section.
    @Published private(set) var runningApps: [RunningAppSnapshot] = []
    @Published var frontmostBundleID: String?
    @Published var accessibilityTrusted: Bool = false
    @Published var badgeByAppName: [String: String] = [:]
    /// Windows currently minimized in other apps (mirrored in docks with `showMinimizedWindows`).
    @Published var minimizedWindows: [MinimizedWindowEntry] = []
    @Published var searchFocusToken: Int = 0
    @Published var openFolderToken: Int = 0
    @Published var pendingOpenFolderID: UUID?
    @Published var scanInProgress: Bool = false
    @Published var importInProgress: Bool = false
    @Published var statusMessage: String = ""
    @Published var appLaunchErrors: [String] = []

    let logger: AppLogger
    let store: ConfigStore
    /// Native-Dock-style launch bounce state; tiles subscribe to it directly.
    let launchBounce: LaunchBounceCenter
    let accessibility = AccessibilityService()
    /// Cached Accessibility menu bars of running apps for the context-menu App Menu submenu.
    let appMenus: AppMenuStore
    let displayManager = DisplayManager()
    let minimizedWindowMonitor: MinimizedWindowMonitor

    var onConfigChanged: (() -> Void)?
    /// Fired on the main thread when the running-application snapshot changes (layout input).
    var onRunningAppsChanged: (() -> Void)?
    /// True only after the deep-hide engine actually applied the system Dock preferences, so a
    /// failed enable never makes layout ignore a still-visible native Dock band.
    var deepHideApplied = false
    /// Fired on the main thread when the mirrored minimized-window list changes (layout input).
    var onMinimizedWindowsChanged: (() -> Void)?
    /// Set by AppDelegate so in-panel buttons can bring up the settings window.
    var onOpenSettings: (() -> Void)?
    /// Installed by transient in-panel editors (folder rename field, folder icon picker) so the
    /// Escape key is consumed by the editor before `DockInstance` dismisses the panel.
    var panelEscapeInterceptor: (() -> Bool)?

    private var iconCache: [String: NSImage] = [:]
    /// Resolved display names for running apps outside the library (cleared on language change).
    private var runningAppNameCache: [String: String] = [:]
    private var trashIcons: [Bool: NSImage] = [:]
    private var trashFullnessCheck: (date: Date, hasItems: Bool)?
    private var iconPrewarmGeneration = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var badgeTimer: Timer?
    private var scanGeneration = 0
    private var badgeRequestInFlight = false
    private var directoryWatcher: DirectoryWatcher?
    /// Config writes are debounced and performed on a serial queue so rapid interactions never
    /// block the main thread on disk I/O or backup copying.
    private let persistenceQueue = DispatchQueue(label: "com.launchdock.config-persistence", qos: .utility)
    private var persistWork: DispatchWorkItem?
    private var pendingPersistence = false

    init(store: ConfigStore, logger: AppLogger) {
        let loaded = store.load()
        self.store = store
        self.logger = logger
        self.appMenus = AppMenuStore(log: { event, fields in logger.log(event, fields) })
        self.config = loaded
        self.launchBounce = LaunchBounceCenter(logger: logger)
        self.minimizedWindowMonitor = MinimizedWindowMonitor(logger: logger)
        self.minimizedWindowMonitor.onChange = { [weak self] entries in
            self?.applyMinimizedWindows(entries)
        }
        L10n.language = loaded.settings.language.resolved()
        if case .corrupt(let url) = store.lastLoadIssue {
            statusMessage = L10n.t(.statusConfigCorrupt, url.lastPathComponent)
            logger.log("config_corrupt_recovered", ["role": "launcher", "quarantined": url.lastPathComponent])
        } else if case .newerSchema(let version, let preserved) = store.lastLoadIssue {
            statusMessage = L10n.t(.statusConfigNewer, "\(version)", preserved.lastPathComponent)
            logger.log("config_newer_schema", ["role": "launcher", "version": version, "preserved": preserved.lastPathComponent])
        }
    }

    func bootstrap() {
        refreshDisplays()
        refreshAccessibility()
        syncRunningApps()
        observeWorkspace()
        ensureDefaultProfileIfNeeded()
        startOrStopBadgeTimer()
        scanApps()
        startDirectoryWatcher()
    }

    func teardown() {
        directoryWatcher?.stop()
        directoryWatcher = nil
        badgeTimer?.invalidate()
        badgeTimer = nil
        launchBounce.stopAll()
        minimizedWindowMonitor.shutdown()
        appMenus.invalidateAll()
        flushPendingPersistence()
        iconPrewarmGeneration += 1
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        for observer in appObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        appObservers.removeAll()
    }

    // MARK: Config persistence

    func commit(_ next: ConfigDocument) {
        let normalized = ConfigValidator.normalized(next)
        L10n.language = normalized.settings.language.resolved()
        config = normalized
        schedulePersistence()
        startOrStopBadgeTimer()
        updateMinimizedWindowMonitor()
        onConfigChanged?()
    }

    private func schedulePersistence() {
        pendingPersistence = true
        persistWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persistNow()
        }
        persistWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func persistNow() {
        persistWork?.cancel()
        persistWork = nil
        guard pendingPersistence else { return }
        pendingPersistence = false
        let snapshot = config
        persistenceQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.store.save(snapshot)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.statusMessage = error.localizedDescription
                    self.logger.log("config_save_failed", ["role": "launcher", "error": error.localizedDescription])
                }
            }
        }
    }

    private func flushPendingPersistence() {
        persistWork?.cancel()
        persistWork = nil
        if pendingPersistence {
            pendingPersistence = false
            let snapshot = config
            persistenceQueue.async { [weak self] in
                try? self?.store.save(snapshot)
            }
        }
        // Wait for any already-scheduled save too, so quitting right after a change never loses it.
        persistenceQueue.sync {}
    }

    func mutateConfig(_ body: (inout ConfigDocument) -> Void) {
        var next = config
        body(&next)
        commit(next)
    }

    /// Runs a mutation on a copy and commits only when it reports an actual change. Drag/drop
    /// no-ops (dropping an item on itself) therefore never trigger a layout refresh.
    @discardableResult
    private func mutateConfigIfChanged(_ body: (inout ConfigDocument) -> Bool) -> Bool {
        var next = config
        guard body(&next) else { return false }
        commit(next)
        return true
    }

    // MARK: Library pagination

    /// Re-packs pages to fit the launchpad grid capacity (e.g. 5 × 9 = 45 on the default drawer)
    /// so pages don't leave large empty rows. No-op when the layout is already packed.
    func reflowPagesIfNeeded(capacity: Int) {
        let cap = max(1, capacity)
        var next = config
        guard LibraryOps.reflowPages(&next.library, capacity: cap) else { return }
        commit(next)
        logger.log("library_pages_reflowed", [
            "role": "launcher",
            "capacity": cap,
            "pages": next.library.pages.count
        ])
    }

    // MARK: Displays

    /// Re-reads screen geometry (frame / visibleFrame, which tracks menu bar + native Dock size
    /// and position). Returns true when displays or display metadata changed.
    @discardableResult
    func refreshDisplays() -> Bool {
        let fresh = displayManager.currentDisplays()
        let geometryChanged = fresh != displays
        // Avoid republishing identical geometry on the 1s poll; SwiftUI views observe `displays`.
        if geometryChanged {
            displays = fresh
        }
        var next = config
        var changed = false
        for display in fresh {
            if var profile = next.displays[display.uuid], profile.displayName != display.name {
                profile.displayName = display.name
                next.displays[display.uuid] = profile
                changed = true
            }
        }
        if changed {
            commit(next)
        }
        return geometryChanged || changed
    }

    func display(for uuid: String) -> ScreenGeometry? {
        displays.first { $0.uuid == uuid }
    }

    private func ensureDefaultProfileIfNeeded() {
        guard config.displays.isEmpty else { return }
        guard let primary = displays.first(where: { $0.isPrimary }) ?? displays.first else { return }
        let behavior = DockBehavior(showBadges: BadgePolicy.defaultShowBadges(masterEnabled: config.settings.experimentalBadgesEnabled))
        let dock = DockConfig(edge: .left, pinned: [.launcher], behavior: behavior)
        var next = config
        next.displays[primary.uuid] = DisplayProfile(displayUUID: primary.uuid, displayName: primary.name, docks: [dock])
        commit(next)
        logger.log("default_profile_created", [
            "role": "launcher",
            "display_uuid": primary.uuid,
            "display_name": primary.name,
            "dock_id": dock.id.uuidString,
            "edge": dock.edge.rawValue
        ])
    }

    // MARK: Workspace state

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didActivateApplicationNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self else { return }
                self.syncRunningApps()
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                switch name {
                case NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification:
                    if let app { self.prefetchAppMenu(for: app) }
                case NSWorkspace.didTerminateApplicationNotification:
                    if let app, let bundleID = app.bundleIdentifier, !bundleID.isEmpty {
                        self.appMenus.forget(bundleID: bundleID)
                    }
                default:
                    break
                }
            }
            workspaceObservers.append(token)
        }
        let appCenter = NotificationCenter.default
        appObservers.append(appCenter.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshAccessibility()
        })
        // Any AppKit context menu begins tracking before it displays: refresh stale app menus so
        // the App Menu submenu gets a fresh snapshot (and an open menu updates in place).
        appObservers.append(appCenter.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshAppMenusForContextMenu()
        })
    }

    func syncRunningApps() {
        let applications = NSWorkspace.shared.runningApplications
        let running = Set(applications.compactMap { $0.bundleIdentifier })
        // Workspace notifications fire in bursts (activate/hide/unhide); publish only real changes
        // so every observing icon view is not rebuilt for each notification.
        if running != runningBundleIDs {
            runningBundleIDs = running
        }
        let snapshots = runningAppSnapshots(from: applications)
        if snapshots != runningApps {
            runningApps = snapshots
            onRunningAppsChanged?()
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if frontmost != frontmostBundleID {
            frontmostBundleID = frontmost
        }
    }

    func isRunning(_ bundleID: String) -> Bool {
        runningBundleIDs.contains(bundleID)
    }

    /// Running regular apps not pinned in `dock`; each dock applies the same rule so every
    /// Dock shows the transient app section while only the dock that pins it drops the duplicate.
    func transientRunningApps(for dock: DockConfig) -> [RunningAppSnapshot] {
        var excluded = SystemApps.excludedLibraryBundleIDs
        if let ownBundleID = Bundle.main.bundleIdentifier {
            excluded.insert(ownBundleID)
        }
        return RunningDockApps.transientApps(
            running: runningApps,
            pinned: dock.pinned,
            excludedBundleIDs: excluded
        )
    }

    /// Display name for a transient running app: library names (language-aware) win.
    func displayName(forRunning app: RunningAppSnapshot) -> String {
        config.library.apps[app.bundleID]?.name ?? app.name
    }

    // MARK: Running app menus (Accessibility)

    /// The App Menu submenu is offered only for a running app when Accessibility is granted;
    /// LaunchDock itself never offers its own menu bar.
    func canShowAppMenu(for appID: String) -> Bool {
        guard accessibilityTrusted, isRunning(appID) else { return false }
        guard let running = runningApplication(for: appID), !running.isTerminated else { return false }
        return running.processIdentifier != getpid()
    }

    /// Presses one item from the application's cached menu tree via Accessibility.
    func pressAppMenuItem(_ appID: String, node: AppMenuNode) {
        guard case .item = node.kind else { return }
        appMenus.press(bundleID: appID, nodeID: node.id, expectedTitle: node.title)
    }

    private func prefetchAppMenu(for app: NSRunningApplication) {
        guard accessibilityTrusted,
              !app.isTerminated,
              app.processIdentifier != getpid(),
              let bundleID = app.bundleIdentifier,
              !bundleID.isEmpty,
              bundleID != "com.apple.dock" else { return }
        guard isAppMenuCandidate(app, bundleID: bundleID) else { return }
        appMenus.prefetch(bundleID: bundleID, pid: app.processIdentifier)
    }

    /// Regular apps always qualify (they appear as transient strip tiles and in the Launchpad
    /// library); background/accessory processes only when they are in the app library, since
    /// only then can the user right-click them. System agents stay untouched.
    private func isAppMenuCandidate(_ app: NSRunningApplication, bundleID: String) -> Bool {
        app.activationPolicy == .regular || config.library.apps[bundleID] != nil
    }

    private func prefetchRunningAppMenus() {
        guard accessibilityTrusted else { return }
        for target in runningAppMenuTargets() {
            appMenus.prefetch(bundleID: target.bundleID, pid: target.pid)
        }
    }

    private func refreshAppMenusForContextMenu() {
        guard accessibilityTrusted else { return }
        for target in runningAppMenuTargets() {
            appMenus.requestRefresh(bundleID: target.bundleID, pid: target.pid)
        }
    }

    /// One deterministic pid per bundle ID among candidate apps (see
    /// `isAppMenuCandidate`), preferring the earliest-launched instance.
    private func runningAppMenuTargets() -> [(bundleID: String, pid: pid_t)] {
        var chosen: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated,
                  app.processIdentifier != getpid(),
                  let bundleID = app.bundleIdentifier,
                  !bundleID.isEmpty,
                  bundleID != "com.apple.dock" else { continue }
            guard isAppMenuCandidate(app, bundleID: bundleID) else { continue }
            if let existing = chosen[bundleID] {
                if (app.launchDate ?? .distantFuture) < (existing.launchDate ?? .distantFuture) {
                    chosen[bundleID] = app
                }
            } else {
                chosen[bundleID] = app
            }
        }
        return chosen.map { (bundleID: $0.key, pid: $0.value.processIdentifier) }
    }

    private func runningAppSnapshots(from applications: [NSRunningApplication]) -> [RunningAppSnapshot] {
        var byBundle: [String: RunningAppSnapshot] = [:]
        for application in applications {
            guard let bundleID = application.bundleIdentifier, !bundleID.isEmpty else { continue }
            let bundleURL = application.bundleURL
            let isRegular = application.activationPolicy == .regular
            let name: String
            if let item = config.library.apps[bundleID] {
                name = item.name
            } else if isRegular, let bundleURL {
                if let cached = runningAppNameCache[bundleID] {
                    name = cached
                } else {
                    let resolved = AppDisplayName.resolvedName(forBundleAt: bundleURL, language: L10n.language)
                    runningAppNameCache[bundleID] = resolved
                    name = resolved
                }
            } else {
                name = application.localizedName ?? bundleID
            }
            let snapshot = RunningAppSnapshot(
                bundleID: bundleID,
                name: name,
                path: bundleURL?.path ?? "",
                launchDate: application.launchDate,
                isRegular: isRegular
            )
            // Multiple running instances of one bundle share a single strip tile; keep the
            // earliest-launched instance deterministically regardless of NSWorkspace order.
            if let existing = byBundle[bundleID] {
                if Self.runningApp(snapshot, launchedBefore: existing) {
                    byBundle[bundleID] = snapshot
                }
            } else {
                byBundle[bundleID] = snapshot
            }
        }
        // Stable order for change detection; the strip sorts by launch date at render time.
        return byBundle.values.sorted { $0.bundleID < $1.bundleID }
    }

    private static func runningApp(_ lhs: RunningAppSnapshot, launchedBefore rhs: RunningAppSnapshot) -> Bool {
        switch (lhs.launchDate, rhs.launchDate) {
        case let (left?, right?) where left != right:
            return left < right
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            break
        }
        let byName = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if byName != .orderedSame { return byName == .orderedAscending }
        return lhs.path < rhs.path
    }

    // MARK: Accessibility & badges

    func refreshAccessibility() {
        let trusted = accessibility.isTrusted
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
            if trusted {
                prefetchRunningAppMenus()
            } else {
                appMenus.invalidateAll()
            }
            logger.log("accessibility_state_changed", ["role": "launcher", "trusted": trusted])
        }
        startOrStopBadgeTimer()
        updateMinimizedWindowMonitor()
    }

    func requestAccessibility() {
        _ = accessibility.requestPrompt()
        // The system prompt can be suppressed after a previous decision, so the permission
        // button also opens Privacy & Security → Accessibility explicitly.
        let settingsOpened = AccessibilityPermission.openSettings()
        logger.log("accessibility_permission_requested", [
            "role": "launcher",
            "settings_opened": settingsOpened
        ])
        refreshAccessibility()
    }

    // MARK: Mirrored minimized windows

    private func updateMinimizedWindowMonitor() {
        let anyDockMirrors = config.displays.values.contains { profile in
            profile.docks.contains { $0.behavior.showMinimizedWindows }
        }
        minimizedWindowMonitor.update(
            enabled: config.settings.docksVisible && anyDockMirrors,
            trusted: accessibilityTrusted
        )
    }

    private func applyMinimizedWindows(_ entries: [MinimizedWindowEntry]) {
        guard entries != minimizedWindows else { return }
        minimizedWindows = entries
        logger.log("minimized_windows_changed", [
            "role": "launcher",
            "count": entries.count
        ])
        onMinimizedWindowsChanged?()
    }

    /// Restores one window mirrored from the native Dock and brings its app forward.
    func restoreMinimizedWindow(_ entry: MinimizedWindowEntry) {
        logger.log("minimized_window_restore_requested", [
            "role": "launcher",
            "bundle_id": entry.bundleID,
            "pid": Int(entry.pid)
        ])
        minimizedWindowMonitor.restore(id: entry.id) { [weak self] restored in
            guard let self else { return }
            guard restored else {
                self.logger.log("minimized_window_restore_failed", [
                    "role": "launcher",
                    "bundle_id": entry.bundleID,
                    "pid": Int(entry.pid)
                ])
                return
            }
            if let running = NSRunningApplication(processIdentifier: entry.pid) {
                if running.isHidden { running.unhide() }
                running.activate(options: [])
            }
            self.logger.log("minimized_window_restored", [
                "role": "launcher",
                "bundle_id": entry.bundleID,
                "pid": Int(entry.pid)
            ])
        }
    }

    private func startOrStopBadgeTimer() {
        let shouldRun = config.settings.experimentalBadgesEnabled && accessibilityTrusted
        if shouldRun {
            guard badgeTimer == nil else { return }
            let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
                self?.refreshBadges()
            }
            RunLoop.main.add(timer, forMode: .common)
            badgeTimer = timer
            refreshBadges()
        } else {
            badgeTimer?.invalidate()
            badgeTimer = nil
            if !badgeByAppName.isEmpty { badgeByAppName = [:] }
        }
    }

    private func refreshBadges() {
        guard config.settings.experimentalBadgesEnabled, accessibility.isTrusted, !badgeRequestInFlight else { return }
        badgeRequestInFlight = true
        let service = accessibility
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let badges = service.readDockBadges()
            DispatchQueue.main.async {
                guard let self else { return }
                self.badgeRequestInFlight = false
                if self.config.settings.experimentalBadgesEnabled,
                   self.accessibilityTrusted,
                   badges != self.badgeByAppName {
                    self.badgeByAppName = badges
                }
            }
        }
    }

    func setBadgesEnabled(_ enabled: Bool) {
        if enabled && !accessibility.isTrusted {
            _ = accessibility.requestPrompt()
        }
        mutateConfig { config in
            BadgePolicy.applyMasterToggle(enabled, to: &config)
        }
        refreshAccessibility()
        logger.log("badges_toggled", ["role": "launcher", "enabled": enabled, "ax_trusted": accessibility.isTrusted])
    }

    func setWindowAvoidanceEnabled(_ enabled: Bool) {
        if enabled && !accessibility.isTrusted {
            _ = accessibility.requestPrompt()
        }
        mutateConfig { $0.settings.windowAvoidanceEnabled = enabled }
        refreshAccessibility()
        logger.log("window_avoidance_toggled", [
            "role": "launcher",
            "enabled": enabled,
            "ax_trusted": accessibility.isTrusted
        ])
    }

    func badge(for app: AppItem) -> String? {
        guard config.settings.experimentalBadgesEnabled, accessibilityTrusted else { return nil }
        return badgeByAppName[app.name]
    }

    // MARK: Library scanning & import

    private func startDirectoryWatcher() {
        let paths = [
            "/Applications",
            "/System/Applications",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        ]
        let watcher = DirectoryWatcher()
        watcher.onChange = { [weak self] in
            guard let self, !self.scanInProgress else { return }
            self.logger.log("app_directories_changed", ["role": "launcher"])
            self.scanApps()
        }
        watcher.start(paths: paths)
        directoryWatcher = watcher
    }

    func scanApps() {
        guard !scanInProgress else { return }
        startScan()
    }

    /// Starts a scan immediately, replacing any in-flight scan (results carry a generation).
    private func startScan() {
        scanInProgress = true
        statusMessage = L10n.t(.statusScanning)
        scanGeneration += 1
        let generation = scanGeneration
        let includeBackgroundApps = config.settings.showBackgroundApps
        let language = config.settings.language.resolved()
        let scanner = AppScanner(includeBackgroundApps: includeBackgroundApps, language: language)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = scanner.scan()
            DispatchQueue.main.async {
                guard let self, generation == self.scanGeneration else { return }
                var next = self.config
                let result = LibraryOps.merge(scanned: scanned, into: &next.library)
                let removedBackground = includeBackgroundApps
                    ? []
                    : LibraryOps.removeBackgroundAppsFromLibrary(&next.library)
                if next.settings.language.resolved() != language {
                    AppDisplayName.updateLibraryNames(&next.library, language: next.settings.language.resolved())
                }
                self.iconCache.removeAll()
                self.scanInProgress = false
                self.commit(next)
                self.prewarmIcons()
                self.statusMessage = L10n.t(.statusScanComplete, "\(next.library.apps.count)", "\(result.added.count)")
                self.logger.log("library_scanned", [
                    "role": "launcher",
                    "apps": next.library.apps.count,
                    "pages": next.library.pages.count,
                    "folders": next.library.folders.count,
                    "added": result.added.count,
                    "newly_missing": result.newlyMissing.count,
                    "newly_missing_ids": result.newlyMissing,
                    "missing_total": next.library.apps.values.filter(\.isMissing).count,
                    "removed_background": removedBackground.count,
                    "include_background_apps": includeBackgroundApps
                ])
            }
        }
    }

    func importLaunchpadLayout() {
        guard !importInProgress else { return }
        importInProgress = true
        statusMessage = L10n.t(.statusImportReading)
        let importer = LaunchpadImporter()
        let dbURL = LaunchpadImporter.defaultDatabaseURL()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try importer.importLibrary(from: dbURL) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.importInProgress = false
                switch result {
                case .success(let imported):
                    self.applyImportedLibrary(imported)
                case .failure(let error):
                    self.statusMessage = L10n.t(.statusImportFailed, error.localizedDescription)
                    self.logger.log("launchpad_import_failed", ["role": "launcher", "reason": error.localizedDescription])
                }
            }
        }
    }

    private func applyImportedLibrary(_ imported: AppLibrary) {
        var next = config
        var mergedApps: [String: AppItem] = [:]
        let existing = config.library.apps
        for (bundleID, var item) in imported.apps {
            if let current = existing[bundleID] {
                item.name = current.name.isEmpty ? item.name : current.name
                item.path = current.path
                item.isSystem = current.isSystem
                item.isMissing = current.isMissing
            } else {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                item.path = url?.path ?? ""
                item.isMissing = url == nil
                item.isSystem = bundleID.hasPrefix("com.apple.")
            }
            mergedApps[bundleID] = item
        }
        // Legacy Launchpad layouts never list Finder; keep the scanned entry so it stays
        // searchable and can be pinned again after the import replaces the library.
        if let finder = existing[SystemApps.finderBundleID] {
            mergedApps[SystemApps.finderBundleID] = finder
        }
        next.library.apps = mergedApps
        next.library.folders = imported.folders
        next.library.pages = imported.pages
        next.library.hidden = []
        AppDisplayName.updateLibraryNames(&next.library, language: next.settings.language.resolved())
        iconCache.removeAll()
        commit(next)
        prewarmIcons()
        statusMessage = L10n.t(.statusImportComplete, "\(mergedApps.count)", "\(next.library.folders.count)")
        logger.log("launchpad_imported", [
            "role": "launcher",
            "apps": mergedApps.count,
            "folders": next.library.folders.count,
            "pages": next.library.pages.count
        ])
    }

    func removeMissingApp(_ bundleID: String) {
        mutateConfig { doc in
            LibraryOps.removeAppPins(bundleID, from: &doc)
            LibraryOps.removeApp(bundleID, from: &doc.library)
        }
        logger.log("missing_app_removed", ["role": "launcher", "bundle_id": bundleID])
    }

    // MARK: Native Dock first-run import

    /// Reads the native Dock preferences (read-only) into a snapshot for the first-run offer.
    func nativeDockMigrationSnapshot() -> NativeDockSnapshot {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        return NativeDockImporter.snapshot(fromDomain: domain)
    }

    /// Applies the native Dock import to the primary display's first dock and records that the
    /// one-time offer was answered.
    @discardableResult
    func applyNativeDockImport(_ snapshot: NativeDockSnapshot) -> NativeDockImportResult? {
        guard let target = nativeDockImportTarget() else {
            logger.log("native_dock_import_failed", ["role": "launcher", "reason": "no_target_dock"])
            return nil
        }
        var next = config
        next.settings.nativeDockImportOffered = true
        guard let result = NativeDockMigration.apply(
            snapshot,
            to: &next,
            displayUUID: target.displayUUID,
            dockID: target.dockID,
            language: next.settings.language.resolved()
        ) else {
            logger.log("native_dock_import_failed", ["role": "launcher", "reason": "target_dock_missing"])
            return nil
        }
        iconCache.removeAll()
        commit(next)
        prewarmIcons()
        if !result.importedAppIDs.isEmpty {
            statusMessage = L10n.t(.statusNativeDockImported, "\(result.importedAppIDs.count)")
        }
        var fields: [String: Any] = [
            "role": "launcher",
            "display_uuid": result.displayUUID,
            "dock_id": result.dockID.uuidString,
            "imported_apps": result.importedAppIDs.count,
            "added_library_apps": result.addedLibraryAppIDs.count,
            "missing_imported": result.addedLibraryAppIDs.filter { next.library.apps[$0]?.isMissing == true },
            "skipped_duplicates": result.skippedDuplicateAppIDs.count,
            "separators": result.separatorCount
        ]
        if let edge = result.appliedEdge { fields["edge"] = edge.rawValue }
        if let autoHide = result.appliedAutoHide { fields["auto_hide"] = autoHide }
        logger.log("native_dock_imported", fields)
        return result
    }

    /// Records that the one-time offer was declined; it is never shown again.
    func declineNativeDockImport(offeredApps: Int) {
        updateSettings { $0.nativeDockImportOffered = true }
        logger.log("native_dock_import_declined", [
            "role": "launcher",
            "offered_apps": offeredApps
        ])
    }

    /// Records that the one-time offer had nothing to import (or the source was unreadable).
    func skipNativeDockImport(reason: String) {
        updateSettings { $0.nativeDockImportOffered = true }
        logger.log("native_dock_import_skipped", ["role": "launcher", "reason": reason])
    }

    private func nativeDockImportTarget() -> (displayUUID: String, dockID: UUID)? {
        if let primary = displays.first(where: { $0.isPrimary }) ?? displays.first,
           let dock = config.displays[primary.uuid]?.docks.first {
            return (primary.uuid, dock.id)
        }
        // Fallback when no screen geometry is available (e.g. a headless launch).
        for uuid in config.displays.keys.sorted() {
            if let dock = config.displays[uuid]?.docks.first {
                return (uuid, dock.id)
            }
        }
        return nil
    }

    // MARK: Icons

    func icon(for app: AppItem) -> NSImage {
        if let cached = iconCache[app.bundleID] { return cached }
        let image: NSImage
        if app.isMissing || app.path.isEmpty || !FileManager.default.fileExists(atPath: app.path) {
            image = NSImage(systemSymbolName: "questionmark.app.dashed", accessibilityDescription: L10n.t(.missingAppDescription))
                ?? NSImage(size: NSSize(width: 64, height: 64))
        } else {
            image = NSWorkspace.shared.icon(forFile: app.path)
        }
        iconCache[app.bundleID] = image
        return image
    }

    /// App icon for a bundle ID that may not be in the library (mirrored minimized windows).
    func icon(forBundleID bundleID: String) -> NSImage {
        if let cached = iconCache[bundleID] { return cached }
        if let app = config.library.apps[bundleID] {
            return icon(for: app)
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }),
           let image = running.icon {
            iconCache[bundleID] = image
            return image
        }
        return NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 64, height: 64))
    }

    /// Loads application icons off the main thread so the first scroll through the grid does not
    /// stall on LaunchServices icon lookups for each newly visible tile.
    func prewarmIcons() {
        iconPrewarmGeneration += 1
        let generation = iconPrewarmGeneration
        let pending = config.library.apps.values.filter {
            !$0.isMissing && !$0.path.isEmpty && iconCache[$0.bundleID] == nil
        }
        guard !pending.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            for app in pending {
                let image = NSWorkspace.shared.icon(forFile: app.path)
                DispatchQueue.main.async { [weak self] in
                    guard let self, generation == self.iconPrewarmGeneration else { return }
                    if self.iconCache[app.bundleID] == nil {
                        self.iconCache[app.bundleID] = image
                    }
                }
            }
        }
    }

    // MARK: Launching

    private func runningApplication(for bundleID: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }
    }

    private func openApp(_ app: AppItem) {
        guard !app.path.isEmpty, FileManager.default.fileExists(atPath: app.path) else {
            logger.log("app_launch_failed", ["role": "launcher", "bundle_id": app.bundleID, "reason": "missing_path"])
            return
        }
        openApplication(at: URL(fileURLWithPath: app.path), bundleID: app.bundleID, name: app.name)
    }

    /// Opens `url` through LaunchServices. For an already-running app this sends a reopen
    /// event (plus activation) to the existing instance, which is what lets apps that keep
    /// running after their last window closes (e.g. NeteaseMusic) create a window again;
    /// `NSRunningApplication.activate` alone never asks them to open one.
    private func openApplication(at url: URL, bundleID: String, name: String) {
        // Native-Dock-style launch bounce: only when the app was not running when opened.
        let wasRunning = runningApplication(for: bundleID) != nil
        if LaunchBouncePolicy.shouldBounce(
            isRunning: wasRunning,
            requiresReopen: SystemApps.requiresReopen(bundleID),
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) {
            launchBounce.begin(bundleID)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            if let error {
                let message = L10n.t(.statusLaunchFailed, name, error.localizedDescription)
                DispatchQueue.main.async {
                    self?.launchBounce.cancel(bundleID, reason: "launch_failed")
                    self?.logger.log("app_launch_failed", ["role": "launcher", "bundle_id": bundleID, "reason": error.localizedDescription])
                    self?.statusMessage = message
                }
            }
        }
    }

    /// Reopens a running app that has no windows through LaunchServices. Prefers the running
    /// instance's own bundle so duplicate copies of the app elsewhere are not opened instead;
    /// falls back to the library's recorded path, then to plain activation.
    private func reopenRunningApp(_ running: NSRunningApplication, libraryApp: AppItem?, bundleID: String) {
        if let url = running.bundleURL, FileManager.default.fileExists(atPath: url.path) {
            openApplication(at: url, bundleID: bundleID, name: libraryApp?.name ?? running.localizedName ?? bundleID)
            return
        }
        if let libraryApp, !libraryApp.path.isEmpty, FileManager.default.fileExists(atPath: libraryApp.path) {
            openApp(libraryApp)
            return
        }
        if running.isHidden { running.unhide() }
        running.activate(options: [])
    }

    /// Used by the expanded panel (Launchpad-style): open or bring forward; never minimizes.
    func launchApp(_ bundleID: String) {
        guard let app = config.library.apps[bundleID] else { return }
        if SystemApps.requiresReopen(bundleID) {
            // Finder never leaves the running state; reopen brings its windows forward or
            // opens a window when none is visible.
            openApp(app)
            logger.log("app_activated", ["role": "launcher", "bundle_id": bundleID])
            return
        }
        if let running = runningApplication(for: bundleID) {
            if accessibility.windowState(pid: running.processIdentifier) == .noWindows {
                // Closed to the background: activate alone shows nothing, reopen creates a window.
                reopenRunningApp(running, libraryApp: app, bundleID: bundleID)
                logger.log("app_reopened", ["role": "launcher", "bundle_id": bundleID])
                return
            }
            if running.isHidden { running.unhide() }
            running.activate(options: [])
            logger.log("app_activated", ["role": "launcher", "bundle_id": bundleID])
        } else {
            openApp(app)
            logger.log("app_launch_requested", ["role": "launcher", "bundle_id": bundleID])
        }
    }

    /// System-Dock-style click behavior for a strip icon, including transient running apps
    /// that are not in the library.
    func handleDockIconTap(_ bundleID: String) {
        let libraryApp = config.library.apps[bundleID]
        let running = runningApplication(for: bundleID)
        guard libraryApp != nil || running != nil else { return }
        let axTrusted = accessibility.isTrusted
        if SystemApps.requiresReopen(bundleID) {
            // Always-running Finder has no launch/activate/minimize cycle for us to drive:
            // reopen through LaunchServices opens a window when none is visible.
            if let libraryApp {
                openApp(libraryApp)
            } else if let running {
                running.activate(options: [])
            }
            logger.log("dock_icon_clicked", [
                "role": "launcher",
                "bundle_id": bundleID,
                "intent": "reopen",
                "ax_trusted": axTrusted
            ])
            return
        }
        let isActive = running?.isActive ?? false
        // An active app whose windows are all minimized (after the first click) must restore
        // them on the next click instead of being asked to minimize again.
        let windowState = running.map { accessibility.windowState(pid: $0.processIdentifier) } ?? .unknown
        let intent = DockClickResolver.intent(
            isRunning: running != nil,
            isActive: isActive,
            axTrusted: axTrusted,
            windowState: windowState
        )
        switch intent {
        case .launch:
            if let libraryApp { openApp(libraryApp) }
        case .activate:
            if let running {
                if running.isHidden { running.unhide() }
                running.activate(options: [])
            }
        case .activateAndRestore:
            if let running {
                let restored = accessibility.restoreMinimizedWindows(pid: running.processIdentifier)
                if running.isHidden { running.unhide() }
                running.activate(options: [])
                if restored > 0 {
                    logger.log("dock_icon_restored", [
                        "role": "launcher",
                        "bundle_id": bundleID,
                        "windows": restored
                    ])
                }
            }
        case .reopen:
            if let running {
                reopenRunningApp(running, libraryApp: libraryApp, bundleID: bundleID)
            } else if let libraryApp {
                openApp(libraryApp)
            }
        case .minimize:
            if let running {
                let count = accessibility.minimizeAllWindows(pid: running.processIdentifier)
                logger.log("dock_icon_minimized", ["role": "launcher", "bundle_id": bundleID, "windows": count])
            }
        case .noop:
            break
        }
        logger.log("dock_icon_clicked", [
            "role": "launcher",
            "bundle_id": bundleID,
            "intent": String(describing: intent),
            "window_state": String(describing: windowState),
            "ax_trusted": axTrusted
        ])
    }

    /// Context-menu action: hide the represented app without quitting it.
    /// `NSRunningApplication.hide()` may report false even when the hide request succeeds, so
    /// treat a live target as accepted and let workspace notifications reflect the state.
    @discardableResult
    func hideApp(_ bundleID: String) -> Bool {
        guard SystemApps.supportsHideQuit(bundleID),
              let running = runningApplication(for: bundleID), !running.isTerminated else { return false }
        _ = running.hide()
        logger.log("app_hidden", [
            "role": "launcher",
            "bundle_id": bundleID
        ])
        return true
    }

    /// Context-menu action: request the represented app to quit.
    @discardableResult
    func quitApp(_ bundleID: String) -> Bool {
        guard SystemApps.supportsHideQuit(bundleID),
              let running = runningApplication(for: bundleID), !running.isTerminated else { return false }
        let requested = running.terminate()
        logger.log("app_quit_requested", [
            "role": "launcher",
            "bundle_id": bundleID,
            "success": requested
        ])
        return requested
    }

    // MARK: Settings mutations

    func updateSettings(_ body: (inout GlobalSettings) -> Void) {
        mutateConfig { body(&$0.settings) }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        updateSettings { $0.launchAtLogin = enabled }
    }

    func setFullscreenMode(_ mode: FullscreenMode) {
        updateSettings { $0.fullscreenMode = mode }
    }

    func setNativeDockDeepHide(_ enabled: Bool) {
        updateSettings { $0.nativeDockDeepHide = enabled }
    }

    func setHotkeyEnabled(_ enabled: Bool) {
        updateSettings { $0.hotkey.enabled = enabled }
    }

    func setDocksVisible(_ visible: Bool) {
        updateSettings { $0.docksVisible = visible }
    }

    func setLanguage(_ preference: LanguagePreference) {
        guard config.settings.language != preference else { return }
        let resolved = preference.resolved()
        var next = config
        next.settings.language = preference
        let renamed = AppDisplayName.updateLibraryNames(&next.library, language: resolved)
        commit(next)
        // Refresh fallback names for running apps that are not in the library.
        runningAppNameCache.removeAll()
        syncRunningApps()
        logger.log("language_changed", [
            "role": "launcher",
            "language": preference.rawValue,
            "resolved_language": resolved.rawValue,
            "renamed_apps": renamed
        ])
    }

    func setShowBackgroundApps(_ enabled: Bool) {
        guard config.settings.showBackgroundApps != enabled else { return }
        updateSettings { $0.showBackgroundApps = enabled }
        logger.log("background_apps_toggled", ["role": "launcher", "enabled": enabled])
        startScan()
    }

    func refreshAllDisplaysAndNotify() {
        refreshDisplays()
        onConfigChanged?()
    }

    // MARK: Dock mutations

    func updateDock(displayUUID: String, dockID: UUID, _ body: (inout DockConfig) -> Void) {
        mutateConfig { doc in
            guard var profile = doc.displays[displayUUID],
                  let index = profile.docks.firstIndex(where: { $0.id == dockID }) else { return }
            body(&profile.docks[index])
            doc.displays[displayUUID] = profile
        }
    }

    @discardableResult
    func addDock(displayUUID: String) -> UUID? {
        let existingEdges = Set(config.displays[displayUUID]?.docks.map(\.edge) ?? [])
        guard let freeEdge = Edge.allCases.first(where: { !existingEdges.contains($0) }) else {
            statusMessage = L10n.t(.statusAllEdgesOccupied)
            return nil
        }
        let behavior = DockBehavior(showBadges: BadgePolicy.defaultShowBadges(masterEnabled: config.settings.experimentalBadgesEnabled))
        let dock = DockConfig(edge: freeEdge, pinned: [.launcher], behavior: behavior)
        var next = config
        var profile = next.displays[displayUUID]
            ?? DisplayProfile(displayUUID: displayUUID, displayName: displays.first(where: { $0.uuid == displayUUID })?.name ?? L10n.t(.displayFallback), docks: [])
        profile.docks.append(dock)
        next.displays[displayUUID] = profile
        commit(next)
        logger.log("dock_added", ["role": "launcher", "display_uuid": displayUUID, "dock_id": dock.id.uuidString, "edge": freeEdge.rawValue])
        return dock.id
    }

    func removeDock(displayUUID: String, dockID: UUID) {
        mutateConfig { doc in
            guard var profile = doc.displays[displayUUID] else { return }
            profile.docks.removeAll { $0.id == dockID }
            if profile.docks.isEmpty {
                doc.displays.removeValue(forKey: displayUUID)
            } else {
                doc.displays[displayUUID] = profile
            }
        }
        logger.log("dock_removed", ["role": "launcher", "display_uuid": displayUUID, "dock_id": dockID.uuidString])
    }

    @discardableResult
    func setDockEdge(displayUUID: String, dockID: UUID, edge: Edge) -> Bool {
        guard let profile = config.displays[displayUUID],
              let current = profile.docks.first(where: { $0.id == dockID }) else { return false }
        if current.edge == edge { return true }
        if profile.docks.contains(where: { $0.id != dockID && $0.edge == edge }) {
            statusMessage = L10n.t(.statusTargetEdgeOccupied)
            return false
        }
        updateDock(displayUUID: displayUUID, dockID: dockID) { $0.edge = edge }
        return true
    }

    @discardableResult
    func copyDock(
        sourceDisplayUUID: String,
        sourceDockID: UUID,
        targetDisplayUUID: String,
        targetEdge: Edge,
        overwrite: Bool
    ) -> CopyDockResult {
        guard let source = config.displays[sourceDisplayUUID]?.docks.first(where: { $0.id == sourceDockID }) else {
            return .sourceMissing
        }
        if sourceDisplayUUID == targetDisplayUUID && source.edge == targetEdge {
            return .invalid
        }
        var next = config
        var targetProfile = next.displays[targetDisplayUUID]
            ?? DisplayProfile(displayUUID: targetDisplayUUID, displayName: displays.first(where: { $0.uuid == targetDisplayUUID })?.name ?? L10n.t(.displayFallback), docks: [])
        let existingIndex = targetProfile.docks.firstIndex { $0.edge == targetEdge }
        if existingIndex != nil && !overwrite {
            return .conflict
        }
        var copied = source
        copied.id = UUID()
        copied.edge = targetEdge
        if let index = existingIndex {
            targetProfile.docks[index] = copied
        } else {
            targetProfile.docks.append(copied)
        }
        next.displays[targetDisplayUUID] = targetProfile
        commit(next)
        logger.log("dock_copied", [
            "role": "launcher",
            "source_display": sourceDisplayUUID,
            "target_display": targetDisplayUUID,
            "target_edge": targetEdge.rawValue,
            "overwrote": overwrite && existingIndex != nil
        ])
        return .success
    }

    // MARK: Pinned items

    func addPin(displayUUID: String, dockID: UUID, item: PinnedItem) {
        updateDock(displayUUID: displayUUID, dockID: dockID) { dock in
            switch item {
            case .launcher:
                if !dock.pinned.contains(.launcher) { dock.pinned.append(item) }
            case .separator:
                // Spacers are repeatable: several gaps can be placed in one dock.
                dock.pinned.append(item)
            default:
                if !dock.pinned.contains(item) { dock.pinned.append(item) }
            }
        }
    }

    /// Appends a repeatable spacer to the dock's pinned strip.
    func addSeparator(displayUUID: String, dockID: UUID) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }) else { return }
        addPin(displayUUID: displayUUID, dockID: dockID, item: .separator)
        logger.log("pin_added", [
            "role": "launcher",
            "kind": "separator",
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "pinned_count": dock.pinned.count + 1
        ])
    }

    func removePin(displayUUID: String, dockID: UUID, at index: Int) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }),
              dock.pinned.indices.contains(index) else { return }
        let removed = dock.pinned[index]
        updateDock(displayUUID: displayUUID, dockID: dockID) { dock in
            guard dock.pinned.indices.contains(index) else { return }
            dock.pinned.remove(at: index)
        }
        logger.log("pin_removed", [
            "role": "launcher",
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "index": index,
            "kind": pinKind(removed)
        ])
    }

    func movePin(displayUUID: String, dockID: UUID, from: Int, to: Int) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }),
              PinnedReorder.destinationIndex(source: from, target: to, count: dock.pinned.count) != nil else { return }
        updateDock(displayUUID: displayUUID, dockID: dockID) { dock in
            _ = PinnedReorder.move(&dock.pinned, from: from, to: to)
        }
        logger.log("pin_reordered", [
            "role": "launcher",
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "from": from,
            "to": to
        ])
    }

    /// Inserts a dragged app/folder/trash at a specific position in the pinned strip. Unique
    /// items (apps, folders, launcher, trash) are ignored when already pinned; spacers are repeatable.
    func insertPin(item: PinnedItem, at index: Int, displayUUID: String, dockID: UUID) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }) else { return }
        switch item {
        case .launcher:
            if dock.pinned.contains(.launcher) { return }
        case .app, .folder, .trash:
            if dock.pinned.contains(item) { return }
        case .separator:
            break
        }
        updateDock(displayUUID: displayUUID, dockID: dockID) { dock in
            let clamped = min(max(index, 0), dock.pinned.count)
            dock.pinned.insert(item, at: clamped)
        }
        logger.log("pin_added", [
            "role": "launcher",
            "kind": pinKind(item),
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "pinned_count": dock.pinned.count + 1
        ])
    }

    private func pinKind(_ item: PinnedItem) -> String {
        switch item {
        case .app: return "app"
        case .folder: return "folder"
        case .launcher: return "launcher"
        case .separator: return "separator"
        case .trash: return "trash"
        }
    }

    func pinAppToDock(appID: String, displayUUID: String, dockID: UUID) {
        guard config.library.apps[appID] != nil else { return }
        let alreadyPinned = config.displays[displayUUID]?.docks
            .first(where: { $0.id == dockID })?
            .pinned.contains(.app(appID)) ?? false
        addPin(displayUUID: displayUUID, dockID: dockID, item: .app(appID))
        logger.log("pin_added", [
            "role": "launcher",
            "kind": "app",
            "bundle_id": appID,
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "already_pinned": alreadyPinned
        ])
    }

    func pinFolderToDock(folderID: UUID, displayUUID: String, dockID: UUID) {
        guard config.library.folders[folderID] != nil else { return }
        let alreadyPinned = config.displays[displayUUID]?.docks
            .first(where: { $0.id == dockID })?
            .pinned.contains(.folder(folderID)) ?? false
        addPin(displayUUID: displayUUID, dockID: dockID, item: .folder(folderID))
        logger.log("pin_added", [
            "role": "launcher",
            "kind": "folder",
            "folder_id": folderID.uuidString,
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "already_pinned": alreadyPinned
        ])
    }

    func pinTrashToDock(displayUUID: String, dockID: UUID) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }) else { return }
        let alreadyPinned = dock.pinned.contains(.trash)
        addPin(displayUUID: displayUUID, dockID: dockID, item: .trash)
        logger.log("pin_added", [
            "role": "launcher",
            "kind": "trash",
            "display_uuid": displayUUID,
            "dock_id": dockID.uuidString,
            "already_pinned": alreadyPinned
        ])
    }

    // MARK: Trash

    /// The user's Trash directory (public FileManager lookup; ~/.Trash as fallback).
    var trashURL: URL {
        FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash", isDirectory: true)
    }

    /// Opens the Trash in Finder. Logs the outcome and surfaces a status message on failure.
    @discardableResult
    func openTrash() -> Bool {
        let opened = NSWorkspace.shared.open(trashURL)
        logger.log("trash_opened", ["role": "launcher", "success": opened])
        if !opened {
            statusMessage = L10n.t(.statusTrashOpenFailed)
        }
        return opened
    }

    /// Native Trash icon; shows the full-can version only when the system lets us list the
    /// Trash directory (no extra permission is requested; without access the empty icon shows).
    func trashIcon() -> NSImage {
        let hasItems = trashHasItems()
        if let cached = trashIcons[hasItems] { return cached }
        let name = hasItems ? "FullTrashIcon" : "TrashIcon"
        let path = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/\(name).icns"
        let image = NSImage(contentsOfFile: path)
            ?? NSImage(systemSymbolName: "trash", accessibilityDescription: L10n.t(.trash))
            ?? NSImage(size: NSSize(width: 128, height: 128))
        trashIcons[hasItems] = image
        return image
    }

    private func trashHasItems() -> Bool {
        let now = Date()
        if let last = trashFullnessCheck, now.timeIntervalSince(last.date) < 2 {
            return last.hasItems
        }
        let hasItems: Bool
        do {
            let items = try FileManager.default.contentsOfDirectory(atPath: trashURL.path)
            hasItems = !items.isEmpty
        } catch {
            // Reading ~/.Trash requires Full Disk Access on modern macOS; stay with the
            // empty-state icon instead of asking for another permission.
            hasItems = false
        }
        trashFullnessCheck = (now, hasItems)
        return hasItems
    }

    // MARK: Library drag & drop mutations

    /// Applies a resolved launchpad grid drop: positional insertion (reordering), creating a
    /// folder with the target app, or adding the app to an existing folder.
    func handleLibraryDrop(payload: String, resolution: LibraryDropResolution) {
        if case .none = resolution { return }

        if let folderID = DragPayload.parseFolder(payload) {
            guard case .insert(let flatIndex) = resolution else { return }
            let moved = mutateConfigIfChanged { doc in
                LibraryOps.moveNodeToFlatIndex(.folder(folderID), flatIndex: flatIndex, in: &doc.library)
            }
            if moved {
                logger.log("library_reordered", [
                    "role": "launcher",
                    "kind": "folder",
                    "folder_id": folderID.uuidString,
                    "flat_index": flatIndex
                ])
            }
            return
        }

        guard let parsed = DragPayload.parseApp(payload) else { return }
        let appID = parsed.appID
        // Dropping an app that currently lives in the Launchpad top bar back into the grid
        // (or onto a folder) unpins it first so the drop takes effect immediately.
        if config.library.pinnedTopApps.contains(appID) {
            let unpinned = mutateConfigIfChanged { doc in
                LibraryOps.unpinTopApp(appID, in: &doc.library)
            }
            if unpinned {
                logger.log("library_top_unpinned", [
                    "role": "launcher",
                    "bundle_id": appID,
                    "reason": "drag_to_grid"
                ])
            }
        }
        switch resolution {
        case .none:
            return
        case .insert(let flatIndex):
            let moved = mutateConfigIfChanged { doc in
                LibraryOps.moveNodeToFlatIndex(.app(appID), flatIndex: flatIndex, in: &doc.library)
            }
            if moved {
                logger.log("library_reordered", [
                    "role": "launcher",
                    "kind": "app",
                    "bundle_id": appID,
                    "flat_index": flatIndex
                ])
            }
        case .combineWithApp(let targetID):
            var createdFolderID: UUID?
            let changed = mutateConfigIfChanged { doc in
                guard let folderID = LibraryOps.combineApp(appID: appID, with: targetID, in: &doc.library) else {
                    return false
                }
                createdFolderID = folderID
                return true
            }
            if changed, let createdFolderID {
                logger.log("library_folder_created", [
                    "role": "launcher",
                    "folder_id": createdFolderID.uuidString,
                    "app_id": appID,
                    "target_app_id": targetID
                ])
            }
        case .addToFolder(let folderID):
            if parsed.sourceFolder == folderID { return }
            let added = mutateConfigIfChanged { doc in
                guard let folder = doc.library.folders[folderID], !folder.appIDs.contains(appID) else { return false }
                return LibraryOps.addApp(appID, toFolder: folderID, in: &doc.library)
            }
            if added {
                logger.log("library_folder_app_added", [
                    "role": "launcher",
                    "folder_id": folderID.uuidString,
                    "app_id": appID
                ])
            }
        }
    }

    /// Drags an app out of a folder back to the folder's page.
    func moveAppOutOfFolder(appID: String, folderID: UUID) {
        mutateConfig { doc in
            _ = LibraryOps.removeAppFromFolder(appID: appID, folderID: folderID, in: &doc.library)
        }
    }

    /// Adds an app dragged onto a folder icon in the strip.
    func dropAppOnPinnedFolder(payload: String, folderID: UUID) {
        guard let parsed = DragPayload.parseApp(payload) else { return }
        mutateConfig { doc in
            _ = LibraryOps.addApp(parsed.appID, toFolder: folderID, in: &doc.library)
        }
    }

    // MARK: Launchpad top pinned apps

    func pinTopApp(_ appID: String) {
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.pinTopApp(appID, in: &doc.library)
        }
        if changed {
            logger.log("library_top_pinned", ["role": "launcher", "bundle_id": appID])
        }
    }

    func unpinTopApp(_ appID: String) {
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.unpinTopApp(appID, in: &doc.library)
        }
        if changed {
            logger.log("library_top_unpinned", ["role": "launcher", "bundle_id": appID])
        }
    }

    func insertTopPin(appID: String, at index: Int) {
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.insertTopApp(appID, at: index, in: &doc.library)
        }
        if changed {
            logger.log("library_top_pinned", [
                "role": "launcher",
                "bundle_id": appID,
                "index": index
            ])
        }
    }

    func moveTopPin(from source: Int, to target: Int) {
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.moveTopApp(from: source, to: target, in: &doc.library)
        }
        if changed {
            logger.log("library_top_reordered", [
                "role": "launcher",
                "from": source,
                "to": target
            ])
        }
    }

    func renameFolder(_ folderID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.renameFolder(folderID, to: trimmed, in: &doc.library)
        }
        if changed {
            logger.log("folder_renamed", [
                "role": "launcher",
                "folder_id": folderID.uuidString,
                "name_length": trimmed.count
            ])
        }
    }

    func setFolderIcon(_ icon: FolderIcon?, for folderID: UUID) {
        let changed = mutateConfigIfChanged { doc in
            LibraryOps.setFolderIcon(icon, for: folderID, in: &doc.library)
        }
        if changed {
            logger.log("folder_icon_changed", [
                "role": "launcher",
                "folder_id": folderID.uuidString,
                "kind": icon?.kind.rawValue ?? "default"
            ])
        }
    }

    func dissolveFolder(_ folderID: UUID) {
        mutateConfig { doc in
            LibraryOps.removeFolderEverywhere(folderID, from: &doc)
        }
        logger.log("folder_dissolved", ["role": "launcher", "folder_id": folderID.uuidString])
    }

    // MARK: Panel focus & logging

    func requestSearchFocus() {
        searchFocusToken += 1
    }

    func requestOpenFolder(_ folderID: UUID) {
        pendingOpenFolderID = folderID
        openFolderToken += 1
    }

    func takePendingOpenFolder() -> UUID? {
        guard let id = pendingOpenFolderID else { return nil }
        pendingOpenFolderID = nil
        return id
    }

    func logSearchQueryChanged(query: String, resultCount: Int) {
        logger.log("search_query_changed", [
            "role": "launcher",
            "query_length": query.count,
            "result_count": resultCount
        ])
    }
}
