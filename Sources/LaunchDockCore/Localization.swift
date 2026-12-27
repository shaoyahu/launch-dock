import Foundation

// MARK: - Language

/// Concrete UI languages shipped with LaunchDock. English is the fallback.
public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// Native name shown in the language selector (same in every UI language).
    public var displayName: String {
        switch self {
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        }
    }
}

/// User-facing language preference stored in the configuration document.
/// `system` follows macOS preferred languages; the other cases are explicit overrides.
public enum LanguagePreference: String, Codable, CaseIterable, Sendable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// Resolves the preference to one of the shipped UI languages.
    /// - Parameter preferredLanguages: ordered macOS preferred-language identifiers
    ///   (`Locale.preferredLanguages` by default).
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        switch self {
        case .system:
            return SystemLanguage.resolve(preferredLanguages: preferredLanguages)
        case .english:
            return .english
        case .simplifiedChinese:
            return .simplifiedChinese
        }
    }

    /// Label shown in the language selector. Language names stay native; the system option is
    /// localized with the current UI language.
    public var displayName: String {
        switch self {
        case .system: return L10n.t(.systemLanguage)
        case .english: return AppLanguage.english.displayName
        case .simplifiedChinese: return AppLanguage.simplifiedChinese.displayName
        }
    }
}

/// Maps a macOS preferred-language list to a shipped UI language.
///
/// The first supported language in preference order wins: any Chinese variant (`zh`, `zh-Hans`,
/// `zh-Hant`, `zh-CN`, `zh-TW`, `zh-HK`, …) maps to Simplified Chinese, any English variant to
/// English. Unsupported languages are skipped; if none match, English is the fallback.
public enum SystemLanguage {
    public static func resolve(preferredLanguages: [String]) -> AppLanguage {
        for identifier in preferredLanguages {
            let normalized = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
            let primary = normalized.split(separator: "-").first.map(String.init) ?? ""
            if primary == "zh" { return .simplifiedChinese }
            if primary == "en" { return .english }
        }
        return .english
    }
}

// MARK: - Keys

public enum L10nKey: String, CaseIterable, Sendable {
    // Shared
    case displayFallback
    case launchpad
    case settings
    case empty
    case folder
    case spacer
    case trash
    case cancelButton
    case importButton
    case remove
    case listSeparator

    // Menu / AppDelegate
    case menuSettings
    case menuHideAllDocks
    case menuShowAllDocks
    case menuRescanApps
    case menuImportLaunchpad
    case menuQuit
    case importConfirmTitle
    case importConfirmMessage
    case nativeDockImportTitle
    case nativeDockImportMessage
    case nativeDockImportDecline
    case hotkeyRegisterFailed
    case launchAtLoginFailed
    case deepHideEnableFailed
    case deepHideRestoreFailed

    // AppModel
    case statusConfigCorrupt
    case statusConfigNewer
    case statusScanning
    case statusScanComplete
    case statusImportReading
    case statusImportFailed
    case statusImportComplete
    case statusNativeDockImported
    case missingAppDescription
    case statusLaunchFailed
    case statusTrashOpenFailed
    case statusAllEdgesOccupied
    case statusTargetEdgeOccupied

    // Dock item context menu
    case contextUnpin
    case contextOpen
    case contextOpenFolder
    case contextOpenLaunchpad
    case contextOpenTrash
    case contextHide
    case contextQuit
    case contextPinToTop
    case contextUnpinTop
    case contextAppMenu
    case contextAppMenuLoading
    case contextAppMenuUnavailable

    // Launchpad panel
    case removedAppLabel
    case removedAppAccessibility
    case searchPlaceholder
    case clearSearch
    case noMatchingApps
    case noAppsYet
    case openSettings
    case addSpacer
    case pinToShelf
    case pinToDock
    case back
    case dissolveFolder
    case dragOutOfFolderHint
    case renameFolder
    case changeFolderIcon
    case folderIconSymbols
    case folderIconEmoji
    case folderIconDefault
    case colorRed
    case colorOrange
    case colorYellow
    case colorGreen
    case colorTeal
    case colorBlue
    case colorIndigo
    case colorPurple
    case colorPink
    case colorGray

    // Settings window
    case toggleOn
    case toggleOff
    case settingsWindowTitle
    case tabGeneral
    case tabDocks
    case tabLibrary
    case tabAbout
    case sidebarSubtitle
    case accessibility
    case authorized
    case unauthorized
    case dismissMessage
    case sectionStartup
    case launchAtLogin
    case showAllDocks
    case sectionLanguage
    case systemLanguage
    case sectionFullscreen
    case sectionHotkey
    case enableGlobalHotkey
    case sectionFullDock
    case axAuthorized
    case axUnauthorized
    case notificationBadges
    case notificationBadgesHelp
    case experimentalBadge
    case windowAvoidance
    case windowAvoidanceHelp
    case minimizeAndRestore
    case sectionNativeDock
    case deepHideSystemDock
    case deepHideHelp
    case accessibilityPermission
    case requestPermission
    case recheckPermission
    case noDisplaysDetected
    case noDockOnDisplay
    case addDock
    case primaryDisplay
    case dockEdge
    case edgeDistance
    case stripSection
    case stripHeight
    case iconSize
    case iconSpacing
    case magnification
    case panelSection
    case panelWidth
    case panelHeight
    case copyTo
    case deleteThisDock
    case behavior
    case showLabels
    case hideInFullscreen
    case autoHide
    case runningIndicators
    case minimizedWindows
    case badgesUnavailableHelp
    case minimizedWindowsUnavailableHelp
    case pinnedItems
    case launcherEntry
    case appsMenu
    case addPinnedItem
    case moveUp
    case moveDown
    case copyTargetOccupiedSuffix
    case copyDockTitle
    case close
    case existingDockChip
    case copyButton
    case copyConflictTitle
    case overwriteButton
    case copyConflictMessage
    case copyInvalidLocation
    case statsApps
    case statsPages
    case statsFolders
    case sectionMaintenance
    case showBackgroundApps
    case showBackgroundAppsHelp
    case sectionMissingApps
    case noMissingApps
    case sectionFolders
    case noFoldersYet
    case importConfirmMessageCleanInstall
    case folderNamePlaceholder
    case folderAppCountOne
    case folderAppCountMany
    case dissolveButton
    case aboutTagline
    case aboutPermissionsDataTitle
    case aboutRowNoTelemetry
    case aboutRowNoScreenRecording
    case aboutRowAccessibilityOnDemand
    case aboutRowLegacyReadOnly
    case aboutKnownLimitsTitle
    case aboutRowFullscreenHeuristic
    case aboutRowBadgeUndocumented
    case aboutRowAutoHideEstimate
    case aboutRowWindowAvoidanceAX
    case aboutRowNoPrivateAPI
    case aboutDistributionTitle
    case aboutRowNoNotarization
    case aboutRowUpgrade
    case aboutRowOpenSource
    case checkForUpdates

    // Core
    case edgeLeft
    case edgeRight
    case edgeBottom
    case edgeTop
    case fullscreenAuto
    case fullscreenAlwaysPinned
    case fullscreenEdgeOnly
    case configEncodeFailed
    case configSaveFailed
    case importDatabaseNotFound
    case importUnreadable
    case importUnsupportedSchema
    case importEmptyLayout
    case importMissingTables
    case importRootPageMissing
    case defaultFolderName
    case deepHideBackupUnreadableOnRestore
    case deepHideEnableCancelledUnreadable
    case deepHideWriteBackupFailed
    case deepHideWritePreferenceFailed
    case deepHideRestartFailed
    case deepHideRollbackFailed
    case deepHideRolledBack
    case deepHideNoBackupToRestore
    case deepHideBackupCorrupt
    case deepHideRestorePreferencesFailed
    case deepHideRestoreWrittenButRestartFailed
    case deepHideRestoreDeleteBackupFailed
    case deepHideReadFailed
    case deepHideParseFailed
}

// MARK: - Catalog

/// Lightweight in-process localization (no resource bundle required).
///
/// The UI language preference is stored in the configuration document (`LanguagePreference`)
/// and defaults to following the system preferred language; `AppModel` resolves it to a concrete
/// `AppLanguage` at launch and on every change. The static default here stays English until then,
/// which also serves as the fallback language.
public enum L10n {
    private static let lock = NSLock()
    private static var storedLanguage: AppLanguage = .english

    public static var language: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedLanguage
        }
        set {
            lock.lock()
            storedLanguage = newValue
            lock.unlock()
        }
    }

    /// Raw template for a key in the given language. Exposed for catalog/placeholder tests.
    public static func template(_ key: L10nKey, in language: AppLanguage) -> String {
        guard let entry = catalog[key] else { return key.rawValue }
        switch language {
        case .english: return entry.en
        case .simplifiedChinese: return entry.zh
        }
    }

    /// Localized string using the current language. `{0}`, `{1}`, ... are replaced by `arguments`.
    public static func t(_ key: L10nKey, _ arguments: String...) -> String {
        format(template(key, in: language), arguments: arguments)
    }

    private static func format(_ template: String, arguments: [String]) -> String {
        guard !arguments.isEmpty else { return template }
        var result = template
        for (index, value) in arguments.enumerated() {
            result = result.replacingOccurrences(of: "{\(index)}", with: value)
        }
        return result
    }

    private static let catalog: [L10nKey: (en: String, zh: String)] = [
        // Shared
        .displayFallback: ("Display", "显示器"),
        .launchpad: ("Launchpad", "启动台"),
        .settings: ("Settings", "设置"),
        .empty: ("Empty", "空"),
        .folder: ("Folder", "文件夹"),
        .spacer: ("Spacer", "间隔"),
        .trash: ("Trash", "废纸篓"),
        .cancelButton: ("Cancel", "取消"),
        .importButton: ("Import", "导入"),
        .remove: ("Remove", "移除"),
        .listSeparator: (", ", "、"),

        // Menu / AppDelegate
        .menuSettings: ("Settings…", "设置…"),
        .menuHideAllDocks: ("Hide All LaunchDocks", "隐藏全部 LaunchDock"),
        .menuShowAllDocks: ("Show All LaunchDocks", "显示全部 LaunchDock"),
        .menuRescanApps: ("Rescan Applications", "重新扫描应用"),
        .menuImportLaunchpad: ("Import Legacy Launchpad Layout…", "导入旧 Launchpad 布局…"),
        .menuQuit: ("Quit LaunchDock", "退出 LaunchDock"),
        .importConfirmTitle: ("Import Legacy Launchpad Layout?", "导入旧 Launchpad 布局？"),
        .importConfirmMessage: (
            "Reads the legacy Launchpad database read-only and replaces the current library layout (pages, folders, and order). Pinned Dock items stay unchanged.",
            "会只读读取系统旧 Launchpad 数据库，并用其中的页面、文件夹与顺序替换当前应用库布局；Dock 常驻项保持不变。"
        ),
        .nativeDockImportTitle: ("Import from the System Dock?", "从系统 Dock 导入？"),
        .nativeDockImportMessage: (
            "The system Dock has {0} pinned apps. Import them and sync the Dock position and auto-hide setting?",
            "系统 Dock 中固定了 {0} 个应用。要导入这些应用，并同步 Dock 位置与自动隐藏设置吗？"
        ),
        .nativeDockImportDecline: ("Not Now", "暂不"),
        .hotkeyRegisterFailed: (
            "Global hotkey registration failed (status {0}). The shortcut may be in use by another app.",
            "全局热键注册失败（状态码 {0}），可能已被其他应用占用"
        ),
        .launchAtLoginFailed: ("Failed to update Launch at Login: {0}", "开机启动设置失败：{0}"),
        .deepHideEnableFailed: ("Failed to deep-hide the system Dock: {0}", "深度隐藏系统 Dock 失败：{0}"),
        .deepHideRestoreFailed: ("Failed to restore system Dock settings: {0}", "恢复系统 Dock 设置失败：{0}"),

        // AppModel
        .statusConfigCorrupt: (
            "The configuration file was corrupt, so defaults were restored. The original file is kept as {0}.",
            "配置文件损坏，已恢复默认配置；原文件保存在 {0}"
        ),
        .statusConfigNewer: (
            "The configuration comes from a newer version (schema {0}). It was kept as {1} and defaults are in use.",
            "配置来自更新版本（schema {0}），已保留为 {1} 并使用默认配置"
        ),
        .statusScanning: ("Scanning applications…", "正在扫描应用…"),
        .statusScanComplete: ("Scanned applications: {0} (new: {1})", "已扫描 {0} 个应用（新增 {1} 个）"),
        .statusImportReading: ("Reading the legacy Launchpad layout…", "正在读取旧 Launchpad 布局…"),
        .statusImportFailed: ("Import failed: {0}", "导入失败：{0}"),
        .statusImportComplete: (
            "Imported legacy Launchpad layout: applications {0}, folders {1}",
            "已导入旧 Launchpad 布局：{0} 个应用，{1} 个文件夹"
        ),
        .statusNativeDockImported: (
            "Imported {0} apps from the system Dock",
            "已从系统 Dock 导入 {0} 个应用"
        ),
        .missingAppDescription: ("Missing app", "缺失应用"),
        .statusLaunchFailed: ("Could not launch {0}: {1}", "无法启动 {0}：{1}"),
        .statusTrashOpenFailed: ("Could not open the Trash", "无法打开废纸篓"),
        .statusAllEdgesOccupied: (
            "All four edges of this display already have a LaunchDock",
            "这块屏幕的四条边都已有 LaunchDock"
        ),
        .statusTargetEdgeOccupied: (
            "The target edge already has a LaunchDock (one per display edge)",
            "目标边已有 LaunchDock（每屏每边只允许一个）"
        ),

        // Dock item context menu
        .contextUnpin: ("Unpin", "取消常驻"),
        .contextOpen: ("Open", "打开"),
        .contextOpenFolder: ("Open Folder", "打开文件夹"),
        .contextOpenLaunchpad: ("Open Launchpad", "打开启动台"),
        .contextOpenTrash: ("Open Trash", "打开废纸篓"),
        .contextHide: ("Hide", "隐藏"),
        .contextQuit: ("Quit", "退出"),
        .contextPinToTop: ("Pin to Top", "置顶"),
        .contextUnpinTop: ("Unpin from Top", "取消置顶"),
        .contextAppMenu: ("App Menu", "应用菜单"),
        .contextAppMenuLoading: ("Loading App Menu…", "正在读取应用菜单…"),
        .contextAppMenuUnavailable: ("App Menu Unavailable", "无法读取应用菜单"),

        // Launchpad panel
        .removedAppLabel: ("Removed", "已移除"),
        .removedAppAccessibility: ("Removed app", "已移除的应用"),
        .searchPlaceholder: ("Search", "搜索"),
        .clearSearch: ("Clear search", "清除搜索"),
        .noMatchingApps: ("No matching apps found", "没有找到匹配的应用"),
        .noAppsYet: ("No apps yet", "还没有应用"),
        .openSettings: ("Open Settings", "打开设置"),
        .addSpacer: ("Add Spacer", "添加间隔"),
        .pinToShelf: ("Pin to {0}", "固定到 {0}"),
        .pinToDock: ("Pin to Dock", "固定到 Dock"),
        .back: ("Back", "返回"),
        .dissolveFolder: ("Dissolve Folder", "解散文件夹"),
        .dragOutOfFolderHint: ("Drag here to move out of the folder", "拖到此处移出文件夹"),
        .renameFolder: ("Rename Folder", "重命名文件夹"),
        .changeFolderIcon: ("Change Icon", "更换图标"),
        .folderIconSymbols: ("Icons", "图标"),
        .folderIconEmoji: ("Emoji", "表情"),
        .folderIconDefault: ("Default", "默认"),
        .colorRed: ("Red", "红色"),
        .colorOrange: ("Orange", "橙色"),
        .colorYellow: ("Yellow", "黄色"),
        .colorGreen: ("Green", "绿色"),
        .colorTeal: ("Teal", "青色"),
        .colorBlue: ("Blue", "蓝色"),
        .colorIndigo: ("Indigo", "靛蓝"),
        .colorPurple: ("Purple", "紫色"),
        .colorPink: ("Pink", "粉色"),
        .colorGray: ("Gray", "灰色"),

        // Settings window
        .toggleOn: ("On", "开"),
        .toggleOff: ("Off", "关"),
        .settingsWindowTitle: ("LaunchDock Settings", "LaunchDock 设置"),
        .tabGeneral: ("General", "通用"),
        .tabDocks: ("Displays & Docks", "显示器与 Dock"),
        .tabLibrary: ("Library", "应用库"),
        .tabAbout: ("About", "关于"),
        .sidebarSubtitle: ("CONSOLE", "控制台"),
        .accessibility: ("Accessibility", "辅助功能"),
        .authorized: ("Granted", "已授权"),
        .unauthorized: ("Not Granted", "未授权"),
        .dismissMessage: ("Dismiss message", "关闭提示"),
        .sectionStartup: ("Startup", "启动"),
        .launchAtLogin: ("Launch at Login", "开机自动启动"),
        .showAllDocks: ("Show All LaunchDocks", "显示全部 LaunchDock"),
        .sectionLanguage: ("Language", "语言"),
        .systemLanguage: ("System", "跟随系统"),
        .sectionFullscreen: ("Full-Screen Behavior", "全屏行为"),
        .sectionHotkey: ("Hotkey", "快捷键"),
        .enableGlobalHotkey: ("Enable Global Hotkey", "启用全局热键"),
        .sectionFullDock: ("Full Dock Mode", "完整 Dock 模式"),
        .axAuthorized: ("AX Granted", "AX 已授权"),
        .axUnauthorized: ("AX Not Granted", "AX 未授权"),
        .notificationBadges: ("Notification Badges", "通知角标"),
        .notificationBadgesHelp: (
            "Experimental: reads AXStatusLabel from the system Dock",
            "实验性：读取系统 Dock 的 AXStatusLabel"
        ),
        .experimentalBadge: ("Experimental", "实验"),
        .windowAvoidance: ("Window Avoidance", "窗口避让"),
        .windowAvoidanceHelp: (
            "Reserves the full edge band for LaunchDock; other app windows are pushed back when they enter it",
            "为 LaunchDock 预留整条边带，其他应用窗口进入时会被推回"
        ),
        .minimizeAndRestore: ("Minimize & Restore", "最小化与恢复"),
        .sectionNativeDock: ("Native Dock", "原生 Dock"),
        .deepHideSystemDock: ("Deep-hide System Dock", "深度隐藏系统 Dock"),
        .deepHideHelp: (
            "Experimental: restores the original preferences when you quit",
            "实验性：退出时恢复原偏好"
        ),
        .accessibilityPermission: ("Accessibility Permission", "辅助功能权限"),
        .requestPermission: ("Request Permission", "请求权限"),
        .recheckPermission: ("Recheck", "重新检查"),
        .noDisplaysDetected: ("No displays detected", "没有检测到显示器"),
        .noDockOnDisplay: ("No LaunchDock on this display yet", "这块屏幕还没有 LaunchDock"),
        .addDock: ("Add Dock", "添加 Dock"),
        .primaryDisplay: ("Primary", "主屏"),
        .dockEdge: ("Edge", "所在边"),
        .edgeDistance: ("Edge Distance", "离边距离"),
        .stripSection: ("Dock Strip", "收起条"),
        .stripHeight: ("Height", "高度"),
        .iconSize: ("Icon Size", "图标大小"),
        .iconSpacing: ("Icon Spacing", "图标间距"),
        .magnification: ("Magnification", "放大"),
        .panelSection: ("Launchpad Panel", "启动台面板"),
        .panelWidth: ("Panel Width", "面板宽度"),
        .panelHeight: ("Panel Height", "面板高度"),
        .copyTo: ("Copy to…", "复制到…"),
        .deleteThisDock: ("Delete This Dock", "删除此 Dock"),
        .behavior: ("Behavior", "行为"),
        .showLabels: ("Show Labels", "显示标签"),
        .hideInFullscreen: ("Hide in Full Screen", "全屏隐藏"),
        .autoHide: ("Auto-hide", "自动隐藏"),
        .runningIndicators: ("Running Indicators", "运行指示"),
        .minimizedWindows: ("Minimized Windows", "最小化窗口"),
        .badgesUnavailableHelp: (
            "Turn on Notification Badges and grant Accessibility first",
            "需要开启通知角标并授权辅助功能"
        ),
        .minimizedWindowsUnavailableHelp: (
            "Grant Accessibility permission to mirror minimized windows",
            "授权辅助功能后可镜像最小化窗口"
        ),
        .pinnedItems: ("Pinned Items", "常驻项"),
        .launcherEntry: ("Launchpad Button", "启动台入口"),
        .appsMenu: ("Apps", "应用"),
        .addPinnedItem: ("Add Pinned Item", "添加固定项"),
        .moveUp: ("Move Up", "上移"),
        .moveDown: ("Move Down", "下移"),
        .copyTargetOccupiedSuffix: (" (LaunchDock exists)", "（已有 LaunchDock）"),
        .copyDockTitle: ("Copy Dock", "复制 Dock"),
        .close: ("Close", "关闭"),
        .existingDockChip: ("Dock Exists", "已有 Dock"),
        .copyButton: ("Copy", "复制"),
        .copyConflictTitle: ("Target Edge Already Has a LaunchDock", "目标边已有 LaunchDock"),
        .overwriteButton: ("Overwrite", "覆盖"),
        .copyConflictMessage: (
            "The existing Dock on the target edge will be replaced. Continue?",
            "覆盖后目标边原有 Dock 的配置会被替换，是否继续？"
        ),
        .copyInvalidLocation: ("Cannot copy to this location", "无法复制到该位置"),
        .statsApps: ("Apps", "应用"),
        .statsPages: ("Pages", "页面"),
        .statsFolders: ("Folders", "文件夹"),
        .sectionMaintenance: ("Maintenance", "维护"),
        .showBackgroundApps: ("Show Background Apps", "显示后台应用"),
        .showBackgroundAppsHelp: (
            "Include menu bar apps and other apps without a Dock icon",
            "包含菜单栏应用等没有 Dock 图标的后台应用"
        ),
        .sectionMissingApps: ("Missing Applications", "缺失的应用"),
        .noMissingApps: ("No missing applications", "没有缺失的应用"),
        .sectionFolders: ("Folders", "文件夹"),
        .noFoldersYet: ("No folders yet", "还没有文件夹"),
        .importConfirmMessageCleanInstall: (
            "Reads the legacy Launchpad database read-only and replaces the current library layout (pages, folders, and order). Pinned Dock items stay unchanged. A clean install has no legacy data to import.",
            "会只读读取系统旧 Launchpad 数据库，并用其中的页面、文件夹与顺序替换当前应用库布局；Dock 常驻项保持不变。全新安装的系统没有旧数据可导入。"
        ),
        .folderNamePlaceholder: ("Folder Name", "文件夹名称"),
        .folderAppCountOne: ("{0} app", "{0} 个应用"),
        .folderAppCountMany: ("{0} apps", "{0} 个应用"),
        .dissolveButton: ("Dissolve", "解散"),
        .aboutTagline: (
            "A Launchpad drawer that lives on your screen edge",
            "屏幕边缘常驻的启动台抽屉"
        ),
        .aboutPermissionsDataTitle: ("Permissions & Data", "权限与数据"),
        .aboutRowNoTelemetry: (
            "No data collection or telemetry; configuration stays on this Mac.",
            "不收集数据，无遥测；配置仅保存在本机。"
        ),
        .aboutRowNoScreenRecording: (
            "No screen-recording permission requested; no window previews.",
            "不请求录屏权限，不提供窗口预览。"
        ),
        .aboutRowAccessibilityOnDemand: (
            "Accessibility permission is requested only when needed; declining it does not affect core launcher features.",
            "辅助功能权限按需申请；拒绝授权不影响启动器核心功能。"
        ),
        .aboutRowLegacyReadOnly: (
            "Legacy Launchpad layouts are imported read-only; original files are never modified.",
            "旧 Launchpad 布局只读导入，不修改原文件。"
        ),
        .aboutKnownLimitsTitle: ("Known Limitations", "已知边界"),
        .aboutRowFullscreenHeuristic: (
            "Full-screen detection is heuristic; borderless windows that cover the screen may be misdetected as full screen.",
            "全屏检测是启发式，铺满屏幕的无边框窗口可能被误判为全屏。"
        ),
        .aboutRowBadgeUndocumented: (
            "Notification badges rely on the undocumented AXStatusLabel attribute and may break after a system update.",
            "通知角标依赖未文档化属性 AXStatusLabel，可能随系统更新失效。"
        ),
        .aboutRowAutoHideEstimate: (
            "When the native Dock auto-hides, its reveal timing cannot be observed, so space is always reserved using an estimated thickness.",
            "原生 Dock 自动隐藏时无法得知其弹出时机，始终按估算厚度预留。"
        ),
        .aboutRowWindowAvoidanceAX: (
            "Window avoidance pushes other windows out of the edge band via Accessibility; it is not system-level workspace reservation.",
            "窗口避让通过辅助功能把其他窗口推出边带，不是系统级工作区预留。"
        ),
        .aboutRowNoPrivateAPI: (
            "No private APIs; system preferences are never modified except when you explicitly enable “Deep-hide System Dock”.",
            "不使用私有 API；除手动开启“深度隐藏系统 Dock”外不修改系统偏好。"
        ),
        .aboutDistributionTitle: ("Distribution & Updates", "分发与更新"),
        .aboutRowNoNotarization: (
            "Not notarized and not on the Mac App Store; follow the README to remove the quarantine flag before running.",
            "不公证、不上架 Mac App Store；按 README 移除隔离标记后运行。"
        ),
        .aboutRowUpgrade: (
            "Updates come from GitHub Releases and are verified with Sparkle (EdDSA); the fixed signing identity keeps Accessibility grants across updates.",
            "更新从 GitHub Releases 下载并由 Sparkle（EdDSA 签名）校验；固定签名身份会让辅助功能授权跨更新保留。"
        ),
        .aboutRowOpenSource: ("Fully open source and free (MIT).", "完全开源免费（MIT）。"),
        .checkForUpdates: ("Check for Updates…", "检查更新…"),

        // Core
        .edgeLeft: ("Left", "左边"),
        .edgeRight: ("Right", "右边"),
        .edgeBottom: ("Bottom", "底边"),
        .edgeTop: ("Top", "顶边"),
        .fullscreenAuto: ("Auto-detect Full Screen", "自动检测全屏"),
        .fullscreenAlwaysPinned: ("Always Visible", "始终常驻"),
        .fullscreenEdgeOnly: ("Edge Trigger Only", "始终只留触发边"),
        .configEncodeFailed: ("Failed to encode configuration", "配置编码失败"),
        .configSaveFailed: ("Failed to save configuration: {0}", "配置写入失败：{0}"),
        .importDatabaseNotFound: (
            "Legacy Launchpad database not found (a clean install has no legacy layout to import)",
            "没有找到旧 Launchpad 数据库（全新安装的系统没有可导入的旧布局）"
        ),
        .importUnreadable: ("Could not read the legacy Launchpad database: {0}", "无法读取旧 Launchpad 数据库：{0}"),
        .importUnsupportedSchema: (
            "Unsupported legacy Launchpad database schema: {0}",
            "旧 Launchpad 数据库结构不受支持：{0}"
        ),
        .importEmptyLayout: (
            "The legacy Launchpad database contains no importable pages",
            "旧 Launchpad 数据库里没有可导入的页面"
        ),
        .importMissingTables: ("missing items/apps tables or required columns", "缺少 items/apps 表或必要列"),
        .importRootPageMissing: ("ROOTPAGE not found", "未找到 ROOTPAGE"),
        .defaultFolderName: ("Folder {0}", "文件夹 {0}"),
        .deepHideBackupUnreadableOnRestore: (
            "Could not read the deep-hide backup ({0}); the backup was kept and system Dock settings were not changed",
            "无法读取深度隐藏备份（{0}）；备份已保留，未修改系统 Dock 设置"
        ),
        .deepHideEnableCancelledUnreadable: (
            "The existing backup file could not be read ({0}); enabling Deep Hide was cancelled to avoid overwriting the original settings",
            "现有备份文件无法读取（{0}），已取消启用深度隐藏以免覆盖原始设置"
        ),
        .deepHideWriteBackupFailed: (
            "Failed to write the deep-hide backup ({0}); system Dock settings were not changed",
            "写入深度隐藏备份失败（{0}）；未修改系统 Dock 设置"
        ),
        .deepHideWritePreferenceFailed: ("Failed to write system Dock preference {0}", "写入系统 Dock 偏好 {0} 失败"),
        .deepHideRestartFailed: ("Failed to restart the system Dock", "重启系统 Dock 失败"),
        .deepHideRollbackFailed: ("{0}; Rollback failed: {1}", "{0}；回滚失败：{1}"),
        .deepHideRolledBack: ("{0}; system Dock settings were rolled back", "{0}；已回滚系统 Dock 设置"),
        .deepHideNoBackupToRestore: (
            "No deep-hide backup file found; system Dock settings cannot be restored",
            "未找到深度隐藏备份文件，无法恢复系统 Dock 设置"
        ),
        .deepHideBackupCorrupt: (
            "The backup file is corrupt or unreadable ({0}); the backup was kept",
            "备份文件损坏或无法读取（{0}）；备份已保留"
        ),
        .deepHideRestorePreferencesFailed: (
            "Failed to restore system Dock preferences ({0}); the backup was kept",
            "恢复系统 Dock 偏好失败（{0}）；备份已保留"
        ),
        .deepHideRestoreWrittenButRestartFailed: (
            "System Dock preferences were written back, but restarting the Dock failed; the backup was kept",
            "系统 Dock 偏好已写回，但重启 Dock 失败；备份已保留"
        ),
        .deepHideRestoreDeleteBackupFailed: (
            "System Dock preferences were restored, but deleting the backup file failed ({0}); the backup was kept",
            "系统 Dock 偏好已恢复，但删除备份文件失败（{0}）；备份已保留"
        ),
        .deepHideReadFailed: ("Read failed: {0}", "读取失败：{0}"),
        .deepHideParseFailed: ("Parse failed: {0}", "解析失败：{0}")
    ]
}
