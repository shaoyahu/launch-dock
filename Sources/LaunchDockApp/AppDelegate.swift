import Foundation
import AppKit
import Combine
import LaunchDockCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var options: AppOptions!
    private var logger: AppLogger!
    private var model: AppModel!
    private var coordinator: DockCoordinator!
    private var hotkeyCenter: HotkeyCenter!
    private var deepDockHider: DeepDockHider!
    private var updateController: UpdateController!

    private var settingsWindowController: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private var settingsMenuItem: NSMenuItem?
    private var checkForUpdatesMenuItem: NSMenuItem?
    private var toggleDocksMenuItem: NSMenuItem?
    private var rescanMenuItem: NSMenuItem?
    private var importMenuItem: NSMenuItem?
    private var quitMenuItem: NSMenuItem?
    private var updateCanCheckCancellable: AnyCancellable?
    private var appObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private var lastAppliedHotkey: HotkeyConfig?
    private var lastAppliedLaunchAtLogin: Bool?
    private var lastAppliedDeepHide: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        options = AppOptions.parse(CommandLine.arguments)
        let store = ConfigStore(directory: options.configDirectory)
        logger = AppLogger(url: options.logURL)
        model = AppModel(store: store, logger: logger)
        model.onOpenSettings = { [weak self] in self?.openSettings() }
        coordinator = DockCoordinator(model: model, logger: logger)
        hotkeyCenter = HotkeyCenter()
        hotkeyCenter.onHotKey = { [weak self] in self?.coordinator.handleHotkey() }
        deepDockHider = DeepDockHider(configDirectory: options.configDirectory, logger: logger)
        updateController = UpdateController()

        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        setupObservers()

        model.onConfigChanged = { [weak self] in self?.configDidChange() }
        logger.log("app_started", [
            "role": "launcher",
            "pid": Int(getpid()),
            "config_dir": options.configDirectory.path,
            "log_file": options.logURL?.path ?? "",
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "macos": ProcessInfo.processInfo.operatingSystemVersionString
        ])

        model.bootstrap()
        coordinator.start()
        // Legacy configs may still hold 24-per-page splits; repack to the default drawer grid.
        model.reflowPagesIfNeeded(capacity: AppLibrary.pageCapacity)
        applySystemSettings(force: true)
        updateStatusMenu()
        logger.log("app_ready", [
            "role": "launcher",
            "config_dir": options.configDirectory.path,
            "accessibility_trusted": model.accessibilityTrusted,
            "accessibility_trusted_for_app": AccessibilityPermission.isTrusted(),
            "display_count": model.displays.count,
            "displays": displayDictionaries(),
            "dock_count": model.config.displays.values.reduce(0) { $0 + $1.docks.count }
        ])
        logger.log("displays", ["role": "launcher", "displays": displayDictionaries()])
        offerNativeDockImportIfNeeded()
        if options.showSettings {
            openSettings()
        }
        updateController.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
        deepDockHider?.restoreIfNeeded()
        model?.teardown()
        for observer in appObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        appObservers.removeAll()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        logger?.log("app_terminating", ["role": "launcher"])
        logger?.flush()
    }

    // MARK: Observers

    private func setupObservers() {
        appObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplaysChanged()
        })
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWake()
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWake()
        })
    }

    private func handleDisplaysChanged() {
        model.refreshDisplays()
        coordinator.refreshAll()
        settingsWindowController?.screenConfigurationDidChange()
        logger.log("displays_changed", ["role": "launcher", "displays": displayDictionaries()])
    }

    private func handleWake() {
        logger.log("system_wake", ["role": "launcher"])
        model.refreshDisplays()
        model.refreshAccessibility()
        coordinator.refreshNow()
        settingsWindowController?.screenConfigurationDidChange()
        updateStatusMenu()
    }

    // MARK: Config side effects

    private func configDidChange() {
        applySystemSettings()
        coordinator.refreshAll()
        updateStatusMenu()
        settingsWindowController?.refreshLocalization()
    }

    private func applySystemSettings(force: Bool = false) {
        let settings = model.config.settings

        if force || lastAppliedHotkey != settings.hotkey {
            hotkeyCenter.register(settings.hotkey)
            lastAppliedHotkey = settings.hotkey
            if settings.hotkey.enabled && hotkeyCenter.lastStatus != noErr {
                model.statusMessage = L10n.t(.hotkeyRegisterFailed, "\(hotkeyCenter.lastStatus)")
                logger.log("hotkey_register_failed", ["role": "launcher", "status": Int(hotkeyCenter.lastStatus)])
            } else if settings.hotkey.enabled {
                logger.log("hotkey_registered", ["role": "launcher", "hotkey": settings.hotkey.displayString])
            }
        }

        if force || lastAppliedLaunchAtLogin != settings.launchAtLogin {
            if let error = LoginItemManager.setEnabled(settings.launchAtLogin) {
                model.statusMessage = L10n.t(.launchAtLoginFailed, error)
                logger.log("login_item_failed", [
                    "role": "launcher",
                    "enabled": settings.launchAtLogin,
                    "error": error
                ])
            }
            lastAppliedLaunchAtLogin = settings.launchAtLogin
        }

        let deepHideAction = DeepHideApplyPlanner.action(
            force: force,
            desired: settings.nativeDockDeepHide,
            lastApplied: lastAppliedDeepHide,
            enabled: deepDockHider.enabled,
            hasPendingBackup: deepDockHider.hasPendingBackup
        )
        switch deepHideAction {
        case .none:
            break
        case .enable:
            if let error = deepDockHider.setEnabled(true) {
                model.statusMessage = L10n.t(.deepHideEnableFailed, error)
                // Do not mark the setting as applied so a later change retries it.
                lastAppliedDeepHide = false
            } else {
                lastAppliedDeepHide = true
            }
        case .disable:
            if let error = deepDockHider.setEnabled(false) {
                model.statusMessage = L10n.t(.deepHideRestoreFailed, error)
                // Keep retrying on later config changes / app termination.
                lastAppliedDeepHide = true
            } else {
                lastAppliedDeepHide = false
            }
        }
        // Layout ignores the native Dock band only when deep-hide is actually in effect; a
        // failed enable keeps treating the system Dock as visible so LaunchDock never overlaps it.
        model.deepHideApplied = lastAppliedDeepHide == true
        if deepHideAction != .none {
            coordinator.refreshAll()
        }
    }

    private func displayDictionaries() -> [[String: Any]] {
        model.displays.map { screen in
            [
                "uuid": screen.uuid,
                "name": screen.name,
                "frame_appkit": rectArray(screen.frame),
                "visible_frame_appkit": rectArray(screen.visibleFrame),
                "cg_frame": rectArray(screen.cgFrame),
                "safe_area_top": Double(screen.safeAreaTop),
                "top_inset": Double(screen.topInset),
                "is_primary": screen.isPrimary,
                "is_builtin": screen.isBuiltin
            ]
        }
    }

    // MARK: Status menu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = MenuBarGlyph.image()
            button.toolTip = "LaunchDock"
        }
        let menu = NSMenu()

        let settingsItem = NSMenuItem(title: L10n.t(.menuSettings), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        settingsMenuItem = settingsItem

        if updateController.isAvailable {
            let updateItem = NSMenuItem(title: L10n.t(.checkForUpdates), action: #selector(checkForUpdatesFromMenu), keyEquivalent: "")
            updateItem.target = self
            updateItem.isEnabled = updateController.canCheckForUpdates
            menu.addItem(updateItem)
            checkForUpdatesMenuItem = updateItem
            updateCanCheckCancellable = updateController.$canCheckForUpdates
                .receive(on: RunLoop.main)
                .sink { [weak self] enabled in
                    self?.checkForUpdatesMenuItem?.isEnabled = enabled
                }
        }

        let toggleItem = NSMenuItem(title: L10n.t(.menuHideAllDocks), action: #selector(toggleDocksVisible), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        toggleDocksMenuItem = toggleItem

        menu.addItem(.separator())

        let rescanItem = NSMenuItem(title: L10n.t(.menuRescanApps), action: #selector(rescanApps), keyEquivalent: "")
        rescanItem.target = self
        menu.addItem(rescanItem)
        rescanMenuItem = rescanItem

        let importItem = NSMenuItem(title: L10n.t(.menuImportLaunchpad), action: #selector(importLayoutFromMenu), keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)
        importMenuItem = importItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.t(.menuQuit), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        quitMenuItem = quitItem

        item.menu = menu
        statusItem = item
        updateStatusMenu()
    }

    private func updateStatusMenu() {
        guard let model else { return }
        settingsMenuItem?.title = L10n.t(.menuSettings)
        checkForUpdatesMenuItem?.title = L10n.t(.checkForUpdates)
        checkForUpdatesMenuItem?.isEnabled = updateController.canCheckForUpdates
        rescanMenuItem?.title = L10n.t(.menuRescanApps)
        importMenuItem?.title = L10n.t(.menuImportLaunchpad)
        quitMenuItem?.title = L10n.t(.menuQuit)
        toggleDocksMenuItem?.title = model.config.settings.docksVisible
            ? L10n.t(.menuHideAllDocks)
            : L10n.t(.menuShowAllDocks)
    }

    // MARK: First-run native Dock import

    private func offerNativeDockImportIfNeeded() {
        guard !model.config.settings.nativeDockImportOffered else { return }
        let snapshot = model.nativeDockMigrationSnapshot()
        guard snapshot.appCount > 0 else {
            model.skipNativeDockImport(reason: "empty")
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.t(.nativeDockImportTitle)
        alert.informativeText = L10n.t(.nativeDockImportMessage, "\(snapshot.appCount)")
        alert.addButton(withTitle: L10n.t(.importButton))
        alert.addButton(withTitle: L10n.t(.nativeDockImportDecline))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        var fields: [String: Any] = [
            "role": "launcher",
            "apps": snapshot.appCount
        ]
        if let edge = snapshot.edge { fields["edge"] = edge.rawValue }
        if let autoHide = snapshot.autoHide { fields["auto_hide"] = autoHide }
        logger.log("native_dock_import_prompted", fields)
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            model.applyNativeDockImport(snapshot)
        } else {
            model.declineNativeDockImport(offeredApps: snapshot.appCount)
        }
    }

    @objc private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(model: model, updater: updateController)
        }
        settingsWindowController?.show()
        logger.log("settings_opened", ["role": "launcher"])
    }

    @objc private func checkForUpdatesFromMenu() {
        updateController.checkForUpdates()
    }

    @objc private func toggleDocksVisible() {
        model.setDocksVisible(!model.config.settings.docksVisible)
    }

    @objc private func rescanApps() {
        model.scanApps()
    }

    @objc private func importLayoutFromMenu() {
        let alert = NSAlert()
        alert.messageText = L10n.t(.importConfirmTitle)
        alert.informativeText = L10n.t(.importConfirmMessage)
        alert.addButton(withTitle: L10n.t(.importButton))
        alert.addButton(withTitle: L10n.t(.cancelButton))
        if alert.runModal() == .alertFirstButtonReturn {
            model.importLaunchpadLayout()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
