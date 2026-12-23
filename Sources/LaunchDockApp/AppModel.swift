import Foundation
import AppKit
import SwiftUI
import Combine
import LaunchDockCore

// MARK: - Drag payload

enum DragPayload {
    static let appPrefix = "launchdock-app:"
    static let folderPrefix = "launchdock-folder:"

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
    @Published var frontmostBundleID: String?
    @Published var accessibilityTrusted: Bool = false
    @Published var badgeByAppName: [String: String] = [:]
    @Published var searchFocusToken: Int = 0
    @Published var openFolderToken: Int = 0
    @Published var pendingOpenFolderID: UUID?
    @Published var scanInProgress: Bool = false
    @Published var importInProgress: Bool = false
    @Published var statusMessage: String = ""
    @Published var appLaunchErrors: [String] = []

    let logger: AppLogger
    let store: ConfigStore
    let accessibility = AccessibilityService()
    let displayManager = DisplayManager()

    var onConfigChanged: (() -> Void)?
    /// Set by AppDelegate so in-panel buttons can bring up the settings window.
    var onOpenSettings: (() -> Void)?

    private var iconCache: [String: NSImage] = [:]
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
        self.config = loaded
        L10n.language = loaded.settings.language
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
        L10n.language = normalized.settings.language
        config = normalized
        schedulePersistence()
        startOrStopBadgeTimer()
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
        let dock = DockConfig(edge: .left, pinned: [.launcher])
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
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.syncRunningApps()
            }
            workspaceObservers.append(token)
        }
        let appCenter = NotificationCenter.default
        appObservers.append(appCenter.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshAccessibility()
        })
    }

    func syncRunningApps() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        // Workspace notifications fire in bursts (activate/hide/unhide); publish only real changes
        // so every observing icon view is not rebuilt for each notification.
        if running != runningBundleIDs {
            runningBundleIDs = running
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if frontmost != frontmostBundleID {
            frontmostBundleID = frontmost
        }
    }

    func isRunning(_ bundleID: String) -> Bool {
        runningBundleIDs.contains(bundleID)
    }

    // MARK: Accessibility & badges

    func refreshAccessibility() {
        let trusted = accessibility.isTrusted
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
            logger.log("accessibility_state_changed", ["role": "launcher", "trusted": trusted])
        }
        startOrStopBadgeTimer()
    }

    func requestAccessibility() {
        _ = accessibility.requestPrompt()
        refreshAccessibility()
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
        mutateConfig { $0.settings.experimentalBadgesEnabled = enabled }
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
        let scanner = AppScanner(includeBackgroundApps: includeBackgroundApps)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = scanner.scan()
            DispatchQueue.main.async {
                guard let self, generation == self.scanGeneration else { return }
                var next = self.config
                let result = LibraryOps.merge(scanned: scanned, into: &next.library)
                let removedBackground = includeBackgroundApps
                    ? []
                    : LibraryOps.removeBackgroundAppsFromLibrary(&next.library)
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
        next.library.apps = mergedApps
        next.library.folders = imported.folders
        next.library.pages = imported.pages
        next.library.hidden = []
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
        let url = URL(fileURLWithPath: app.path)
        guard !app.path.isEmpty, FileManager.default.fileExists(atPath: app.path) else {
            logger.log("app_launch_failed", ["role": "launcher", "bundle_id": app.bundleID, "reason": "missing_path"])
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            if let error {
                let message = L10n.t(.statusLaunchFailed, app.name, error.localizedDescription)
                DispatchQueue.main.async {
                    self?.logger.log("app_launch_failed", ["role": "launcher", "bundle_id": app.bundleID, "reason": error.localizedDescription])
                    self?.statusMessage = message
                }
            }
        }
    }

    /// Used by the expanded panel (Launchpad-style): open or bring forward; never minimizes.
    func launchApp(_ bundleID: String) {
        guard let app = config.library.apps[bundleID] else { return }
        if let running = runningApplication(for: bundleID) {
            if running.isHidden { running.unhide() }
            running.activate(options: [])
            logger.log("app_activated", ["role": "launcher", "bundle_id": bundleID])
        } else {
            openApp(app)
            logger.log("app_launch_requested", ["role": "launcher", "bundle_id": bundleID])
        }
    }

    /// System-Dock-style click behavior for a strip icon.
    func handleDockIconTap(_ bundleID: String) {
        guard let app = config.library.apps[bundleID] else { return }
        let running = runningApplication(for: bundleID)
        let isActive = running?.isActive ?? false
        let axTrusted = accessibility.isTrusted
        let intent = DockClickResolver.intent(isRunning: running != nil, isActive: isActive, axTrusted: axTrusted)
        switch intent {
        case .launch:
            openApp(app)
        case .activate:
            if let running {
                if running.isHidden { running.unhide() }
                running.activate(options: [])
            }
        case .activateAndRestore:
            if let running {
                _ = accessibility.restoreMinimizedWindows(pid: running.processIdentifier)
                if running.isHidden { running.unhide() }
                running.activate(options: [])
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
            "ax_trusted": axTrusted
        ])
    }

    /// Context-menu action: hide the represented app without quitting it.
    /// `NSRunningApplication.hide()` may report false even when the hide request succeeds, so
    /// treat a live target as accepted and let workspace notifications reflect the state.
    @discardableResult
    func hideApp(_ bundleID: String) -> Bool {
        guard let running = runningApplication(for: bundleID), !running.isTerminated else { return false }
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
        guard let running = runningApplication(for: bundleID), !running.isTerminated else { return false }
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

    func setLanguage(_ language: AppLanguage) {
        guard config.settings.language != language else { return }
        updateSettings { $0.language = language }
        logger.log("language_changed", ["role": "launcher", "language": language.rawValue])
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
        let dock = DockConfig(edge: freeEdge, pinned: [.launcher])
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

    /// Inserts a dragged app/folder at a specific position in the pinned strip. Unique items
    /// (apps, folders, launcher) are ignored when already pinned; spacers are repeatable.
    func insertPin(item: PinnedItem, at index: Int, displayUUID: String, dockID: UUID) {
        guard let dock = config.displays[displayUUID]?.docks.first(where: { $0.id == dockID }) else { return }
        switch item {
        case .launcher:
            if dock.pinned.contains(.launcher) { return }
        case .app, .folder:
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

    // MARK: Library drag & drop mutations

    func handleLibraryDrop(payload: String, target: LibraryNode, locationX: CGFloat, tileWidth: CGFloat, page: Int) {
        if let folderID = DragPayload.parseFolder(payload) {
            mutateConfig { doc in
                _ = LibraryOps.moveNode(.folder(folderID), toPage: page, index: nil, in: &doc.library)
            }
            return
        }
        guard let parsed = DragPayload.parseApp(payload) else { return }
        let appID = parsed.appID
        let sourceFolder = parsed.sourceFolder
        let ratio = tileWidth > 0 ? locationX / tileWidth : 0.5
        // The whole icon (except narrow leading/trailing reorder zones) is a folder target,
        // so dropping an app onto another app reliably creates a folder like Launchpad.
        let reorder = ratio < 0.15 || ratio > 0.85
        var createdFolderID: UUID?
        var folderTargetAppID: String?
        var addedToFolderID: UUID?
        mutateConfig { doc in
            switch target {
            case .app(let targetID):
                if appID == targetID { return }
                if reorder {
                    if let sourceFolder {
                        _ = LibraryOps.removeAppFromFolder(appID: appID, folderID: sourceFolder, toPage: page, in: &doc.library)
                    }
                    let moved = LibraryOps.moveTopLevelNode(.app(appID), beforeOrAfter: .app(targetID), after: ratio > 0.85, in: &doc.library)
                    if !moved {
                        _ = LibraryOps.moveApp(appID, toPage: page, index: nil, in: &doc.library)
                    }
                } else {
                    if let folderID = LibraryOps.combineApp(appID: appID, with: targetID, in: &doc.library) {
                        createdFolderID = folderID
                        folderTargetAppID = targetID
                    }
                }
            case .folder(let folderID):
                if sourceFolder == folderID { return }
                if LibraryOps.addApp(appID, toFolder: folderID, in: &doc.library) {
                    addedToFolderID = folderID
                }
            }
        }
        if let createdFolderID {
            logger.log("library_folder_created", [
                "role": "launcher",
                "folder_id": createdFolderID.uuidString,
                "app_id": appID,
                "target_app_id": folderTargetAppID ?? ""
            ])
        } else if let addedToFolderID {
            logger.log("library_folder_app_added", [
                "role": "launcher",
                "folder_id": addedToFolderID.uuidString,
                "app_id": appID
            ])
        }
    }

    func handleLibraryDropToEnd(payload: String, page: Int) {
        if let folderID = DragPayload.parseFolder(payload) {
            mutateConfig { doc in
                _ = LibraryOps.moveNode(.folder(folderID), toPage: page, index: nil, in: &doc.library)
            }
            return
        }
        guard let parsed = DragPayload.parseApp(payload) else { return }
        mutateConfig { doc in
            _ = LibraryOps.moveApp(parsed.appID, toPage: page, index: nil, in: &doc.library)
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

    func renameFolder(_ folderID: UUID, to name: String) {
        mutateConfig { doc in
            _ = LibraryOps.renameFolder(folderID, to: name, in: &doc.library)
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
