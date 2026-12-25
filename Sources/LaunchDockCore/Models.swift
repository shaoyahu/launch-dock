import Foundation

// MARK: - Edges

public enum Edge: String, Codable, CaseIterable, Sendable {
    case left, right, bottom, top

    public var isVertical: Bool { self == .left || self == .right }

    public var displayName: String {
        switch self {
        case .left: return L10n.t(.edgeLeft)
        case .right: return L10n.t(.edgeRight)
        case .bottom: return L10n.t(.edgeBottom)
        case .top: return L10n.t(.edgeTop)
        }
    }
}

// MARK: - Application library

public struct AppItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var path: String
    public var isSystem: Bool
    public var isMissing: Bool

    public init(bundleID: String, name: String, path: String, isSystem: Bool = false, isMissing: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.isSystem = isSystem
        self.isMissing = isMissing
    }
}

public struct AppFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var appIDs: [String]
    /// Optional custom icon; `nil` keeps the automatic preview of the folder's apps.
    public var icon: FolderIcon?

    public init(id: UUID = UUID(), name: String, appIDs: [String], icon: FolderIcon? = nil) {
        self.id = id
        self.name = name
        self.appIDs = appIDs
        self.icon = icon
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, appIDs, icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        appIDs = try c.decodeIfPresent([String].self, forKey: .appIDs) ?? []
        // Legacy documents have no `icon` key; a malformed icon falls back to the default preview
        // instead of failing the whole configuration load.
        if let decoded = try? c.decodeIfPresent(FolderIcon.self, forKey: .icon) {
            icon = decoded.sanitized()
        } else {
            icon = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(appIDs, forKey: .appIDs)
        try c.encodeIfPresent(icon, forKey: .icon)
    }
}

public enum LibraryNode: Codable, Equatable, Sendable {
    case app(String)
    case folder(UUID)

    public var appID: String? {
        if case .app(let id) = self { return id }
        return nil
    }

    public var folderID: UUID? {
        if case .folder(let id) = self { return id }
        return nil
    }
}

/// A library node flattened out of the stored pages for the continuously scrolling grid.
public struct FlatLibraryNode: Equatable, Sendable {
    public var node: LibraryNode
    /// Index of the stored page this node originally lives on (used by drag-and-drop moves).
    public var pageIndex: Int

    public init(node: LibraryNode, pageIndex: Int) {
        self.node = node
        self.pageIndex = pageIndex
    }
}

public struct AppLibrary: Codable, Equatable, Sendable {
    /// Default page capacity, matching the 5 × 9 grid of the default 580pt edge drawer.
    public static let pageCapacity = 45

    public var apps: [String: AppItem]
    public var folders: [UUID: AppFolder]
    public var pages: [[LibraryNode]]
    public var hidden: Set<String>
    /// Apps pinned to the fixed top area of the Launchpad panel (always visible while scrolling).
    public var pinnedTopApps: [String]

    public init(
        apps: [String: AppItem] = [:],
        folders: [UUID: AppFolder] = [:],
        pages: [[LibraryNode]] = [[]],
        hidden: Set<String> = [],
        pinnedTopApps: [String] = []
    ) {
        self.apps = apps
        self.folders = folders
        self.pages = pages
        self.hidden = hidden
        self.pinnedTopApps = pinnedTopApps
    }

    public static var empty: AppLibrary { AppLibrary() }

    private enum CodingKeys: String, CodingKey {
        case apps, folders, pages, hidden, pinnedTopApps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        apps = try container.decodeIfPresent([String: AppItem].self, forKey: .apps) ?? [:]
        // Stored on disk as an object keyed by UUID string (dictionaries with UUID keys
        // would otherwise be encoded as alternating arrays by JSONEncoder).
        let folderMap = try container.decodeIfPresent([String: AppFolder].self, forKey: .folders) ?? [:]
        var parsedFolders: [UUID: AppFolder] = [:]
        for (key, folder) in folderMap {
            if let id = UUID(uuidString: key) {
                parsedFolders[id] = folder
            }
        }
        folders = parsedFolders
        let decodedPages = try container.decodeIfPresent([[LibraryNode]].self, forKey: .pages) ?? [[]]
        pages = decodedPages.isEmpty ? [[]] : decodedPages
        hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        pinnedTopApps = try container.decodeIfPresent([String].self, forKey: .pinnedTopApps) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(apps, forKey: .apps)
        var folderMap: [String: AppFolder] = [:]
        for (id, folder) in folders {
            folderMap[id.uuidString] = folder
        }
        try container.encode(folderMap, forKey: .folders)
        try container.encode(pages, forKey: .pages)
        try container.encode(hidden, forKey: .hidden)
        try container.encode(pinnedTopApps, forKey: .pinnedTopApps)
    }
}

// MARK: - Dock model

public enum PinnedItem: Codable, Equatable, Sendable {
    case app(String)
    case folder(UUID)
    case launcher
    case separator
    /// Optional Trash can; only present when the user adds it.
    case trash
}

/// Pure ordering rules for dragging pinned items inside the collapsed dock strip.
public enum PinnedReorder {
    /// Destination index in the post-removal array when the dragged item takes `target`'s slot.
    /// Returns nil for invalid indices, a self-drop, or a single-item list.
    public static func destinationIndex(source: Int, target: Int, count: Int) -> Int? {
        guard count > 1,
              source >= 0, source < count,
              target >= 0, target < count,
              source != target else { return nil }
        return target
    }

    /// Moves the pinned item at `source` so it occupies `target`'s old slot, preserving all
    /// other items' relative order. Returns true when the order changed.
    @discardableResult
    public static func move(_ pinned: inout [PinnedItem], from source: Int, to target: Int) -> Bool {
        guard let destination = destinationIndex(source: source, target: target, count: pinned.count) else {
            return false
        }
        let item = pinned.remove(at: source)
        pinned.insert(item, at: destination)
        return true
    }
}

public struct DockAppearance: Codable, Equatable, Sendable {
    public static let defaultIconSize: Double = 48
    public static let defaultSpacing: Double = 10
    public static let defaultMagnification: Double = 0
    public static let defaultStripHeight: Double = 76
    public static let defaultPanelWidth: Double = 580
    public static let defaultPanelHeight: Double = 440
    public static let defaultPanelIconSize: Double = 58
    public static let defaultPanelSpacing: Double = 12

    /// Collapsed-strip icon size in points, clamped to 28...96.
    public var iconSize: Double
    /// Spacing between collapsed-strip items in points, clamped to 0...32.
    public var spacing: Double
    /// Pointer magnification strength for the collapsed strip (0 = off, 1 = largest).
    /// Each dock stores its own value, matching the system Dock's per-Dock magnification feel.
    public var magnification: Double
    public var showLabels: Bool
    /// Distance between the dock content and the screen edge (0...40pt).
    /// When a native Dock shares the edge, this is added on top of
    /// `nativeDockThickness + 8pt`.
    public var edgeMargin: Double
    /// Collapsed-strip thickness in points (height on bottom/top, width on left/right),
    /// clamped to 64...160. Content still grows the strip when icons or labels need more room.
    public var stripHeight: Double
    /// Expanded Launchpad panel width on left/right edges, clamped to 280...900.
    public var panelWidth: Double
    /// Expanded Launchpad panel height on top/bottom edges, clamped to 180...900.
    public var panelHeight: Double
    /// Expanded Launchpad grid icon size in points, clamped to 28...96.
    public var panelIconSize: Double
    /// Spacing between Launchpad grid tiles in points, clamped to 0...40.
    public var panelSpacing: Double

    public init(
        iconSize: Double = DockAppearance.defaultIconSize,
        spacing: Double = DockAppearance.defaultSpacing,
        magnification: Double = DockAppearance.defaultMagnification,
        showLabels: Bool = false,
        edgeMargin: Double = 0,
        stripHeight: Double = DockAppearance.defaultStripHeight,
        panelWidth: Double = DockAppearance.defaultPanelWidth,
        panelHeight: Double = DockAppearance.defaultPanelHeight,
        panelIconSize: Double = DockAppearance.defaultPanelIconSize,
        panelSpacing: Double = DockAppearance.defaultPanelSpacing
    ) {
        self.iconSize = Self.clampIcon(iconSize)
        self.spacing = Self.clampSpacing(spacing)
        self.magnification = Self.clampMagnification(magnification)
        self.showLabels = showLabels
        self.edgeMargin = Self.clampMargin(edgeMargin)
        self.stripHeight = Self.clampStripHeight(stripHeight)
        self.panelWidth = Self.clampPanelWidth(panelWidth)
        self.panelHeight = Self.clampPanelHeight(panelHeight)
        self.panelIconSize = Self.clampPanelIconSize(panelIconSize)
        self.panelSpacing = Self.clampPanelSpacing(panelSpacing)
    }

    private enum CodingKeys: String, CodingKey {
        case iconSize, spacing, magnification, showLabels, edgeMargin
        case stripHeight, panelWidth, panelHeight, panelIconSize, panelSpacing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            iconSize: try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? Self.defaultIconSize,
            spacing: try c.decodeIfPresent(Double.self, forKey: .spacing) ?? Self.defaultSpacing,
            magnification: try c.decodeIfPresent(Double.self, forKey: .magnification) ?? Self.defaultMagnification,
            showLabels: try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? false,
            edgeMargin: try c.decodeIfPresent(Double.self, forKey: .edgeMargin) ?? 0,
            stripHeight: try c.decodeIfPresent(Double.self, forKey: .stripHeight) ?? Self.defaultStripHeight,
            panelWidth: try c.decodeIfPresent(Double.self, forKey: .panelWidth) ?? Self.defaultPanelWidth,
            panelHeight: try c.decodeIfPresent(Double.self, forKey: .panelHeight) ?? Self.defaultPanelHeight,
            panelIconSize: try c.decodeIfPresent(Double.self, forKey: .panelIconSize) ?? Self.defaultPanelIconSize,
            panelSpacing: try c.decodeIfPresent(Double.self, forKey: .panelSpacing) ?? Self.defaultPanelSpacing
        )
    }

    public static func clampIcon(_ value: Double) -> Double { min(max(value, 28), 96) }
    public static func clampSpacing(_ value: Double) -> Double { min(max(value, 0), 32) }
    public static func clampMagnification(_ value: Double) -> Double {
        guard value.isFinite else { return defaultMagnification }
        return min(max(value, 0), 1)
    }
    public static func clampMargin(_ value: Double) -> Double { min(max(value, 0), 40) }
    public static func clampStripHeight(_ value: Double) -> Double { min(max(value, 64), 160) }
    public static func clampPanelWidth(_ value: Double) -> Double { min(max(value, 280), 900) }
    public static func clampPanelHeight(_ value: Double) -> Double { min(max(value, 180), 900) }
    public static func clampPanelIconSize(_ value: Double) -> Double { min(max(value, 28), 96) }
    public static func clampPanelSpacing(_ value: Double) -> Double { min(max(value, 0), 40) }
}

public struct DockBehavior: Codable, Equatable, Sendable {
    public var hideInFullscreen: Bool
    /// When true the collapsed strip auto-hides when unused and appears on edge hover/hotkey.
    public var autoHide: Bool
    public var revealDelay: Double
    public var hideDelay: Double
    public var showRunningIndicators: Bool
    public var showBadges: Bool
    /// Mirror windows minimized to the native Dock as extra items in this dock's strip (opt-in, Accessibility).
    public var showMinimizedWindows: Bool

    public init(
        hideInFullscreen: Bool = true,
        autoHide: Bool = true,
        revealDelay: Double = 0.08,
        hideDelay: Double = 0.45,
        showRunningIndicators: Bool = true,
        showBadges: Bool = false,
        showMinimizedWindows: Bool = false
    ) {
        self.hideInFullscreen = hideInFullscreen
        self.autoHide = autoHide
        self.revealDelay = max(0, revealDelay)
        self.hideDelay = max(0, hideDelay)
        self.showRunningIndicators = showRunningIndicators
        self.showBadges = showBadges
        self.showMinimizedWindows = showMinimizedWindows
    }

    private enum CodingKeys: String, CodingKey { case hideInFullscreen, autoHide, revealDelay, hideDelay, showRunningIndicators, showBadges, showMinimizedWindows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            hideInFullscreen: try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? true,
            autoHide: try c.decodeIfPresent(Bool.self, forKey: .autoHide) ?? true,
            revealDelay: try c.decodeIfPresent(Double.self, forKey: .revealDelay) ?? 0.08,
            hideDelay: try c.decodeIfPresent(Double.self, forKey: .hideDelay) ?? 0.45,
            showRunningIndicators: try c.decodeIfPresent(Bool.self, forKey: .showRunningIndicators) ?? true,
            showBadges: try c.decodeIfPresent(Bool.self, forKey: .showBadges) ?? false,
            showMinimizedWindows: try c.decodeIfPresent(Bool.self, forKey: .showMinimizedWindows) ?? false
        )
    }
}

public struct DockConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var edge: Edge
    public var pinned: [PinnedItem]
    public var appearance: DockAppearance
    public var behavior: DockBehavior

    public init(
        id: UUID = UUID(),
        edge: Edge,
        pinned: [PinnedItem] = [.launcher],
        appearance: DockAppearance = DockAppearance(),
        behavior: DockBehavior = DockBehavior()
    ) {
        self.id = id
        self.edge = edge
        self.pinned = pinned
        self.appearance = appearance
        self.behavior = behavior
    }

    private enum CodingKeys: String, CodingKey { case id, edge, pinned, appearance, behavior }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        edge = try c.decodeIfPresent(Edge.self, forKey: .edge) ?? .left
        pinned = try c.decodeIfPresent([PinnedItem].self, forKey: .pinned) ?? [.launcher]
        appearance = try c.decodeIfPresent(DockAppearance.self, forKey: .appearance) ?? DockAppearance()
        behavior = try c.decodeIfPresent(DockBehavior.self, forKey: .behavior) ?? DockBehavior()
    }
}

public struct DisplayProfile: Codable, Equatable, Sendable {
    public var displayUUID: String
    public var displayName: String
    public var docks: [DockConfig]

    public init(displayUUID: String, displayName: String = "", docks: [DockConfig] = []) {
        self.displayUUID = displayUUID
        self.displayName = displayName
        self.docks = docks
    }

    private enum CodingKeys: String, CodingKey { case displayUUID, displayName, docks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayUUID = try c.decodeIfPresent(String.self, forKey: .displayUUID) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        docks = try c.decodeIfPresent([DockConfig].self, forKey: .docks) ?? []
    }
}

// MARK: - Settings

public enum FullscreenMode: String, Codable, CaseIterable, Sendable {
    case auto
    case alwaysPinned
    case edgeOnly

    public var displayName: String {
        switch self {
        case .auto: return L10n.t(.fullscreenAuto)
        case .alwaysPinned: return L10n.t(.fullscreenAlwaysPinned)
        case .edgeOnly: return L10n.t(.fullscreenEdgeOnly)
        }
    }
}

public struct HotkeyConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var keyCode: UInt32
    public var modifiers: UInt32

    /// Control + Option + Space (Carbon virtual key codes).
    public static let defaultHotkey = HotkeyConfig(enabled: true, keyCode: 49, modifiers: 0x1800)

    /// Presets offered in Settings (all avoid the system Dock's Option-Command-D).
    public static let presets: [HotkeyConfig] = [
        HotkeyConfig(enabled: true, keyCode: 49, modifiers: 0x1800), // ⌃⌥Space
        HotkeyConfig(enabled: true, keyCode: 49, modifiers: 0x0900), // ⌘⌥Space
        HotkeyConfig(enabled: true, keyCode: 37, modifiers: 0x1800), // ⌃⌥L
        HotkeyConfig(enabled: true, keyCode: 37, modifiers: 0x0900)  // ⌘⌥L
    ]

    public init(enabled: Bool = true, keyCode: UInt32 = 49, modifiers: UInt32 = 0x1800) {
        self.enabled = enabled
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    private enum CodingKeys: String, CodingKey { case enabled, keyCode, modifiers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            keyCode: try c.decodeIfPresent(UInt32.self, forKey: .keyCode) ?? 49,
            modifiers: try c.decodeIfPresent(UInt32.self, forKey: .modifiers) ?? 0x1800
        )
    }

    public var displayString: String {
        var text = ""
        if modifiers & 0x0100 != 0 { text += "⌘" }
        if modifiers & 0x1000 != 0 { text += "⌃" }
        if modifiers & 0x0800 != 0 { text += "⌥" }
        if modifiers & 0x0200 != 0 { text += "⇧" }
        switch keyCode {
        case 49: text += "Space"
        case 37: text += "L"
        case 38: text += "J"
        case 40: text += "K"
        default: text += "Key\(keyCode)"
        }
        return text
    }
}

public struct GlobalSettings: Codable, Equatable, Sendable {
    public var hotkey: HotkeyConfig
    public var launchAtLogin: Bool
    public var showMenuBarIcon: Bool
    public var fullscreenMode: FullscreenMode
    public var experimentalBadgesEnabled: Bool
    public var nativeDockDeepHide: Bool
    public var docksVisible: Bool
    /// When Accessibility is granted, keep other apps' standard windows outside
    /// the full edge bands reserved by LaunchDock (opt-in full Dock feature; defaults on).
    public var windowAvoidanceEnabled: Bool
    /// Include `LSUIElement` background apps (menu bar apps without a Dock icon) in the library.
    /// Defaults on; toggling rescans and adds/removes them.
    public var showBackgroundApps: Bool
    /// UI language preference: follows the system by default; English / Simplified Chinese are
    /// explicit overrides. Stored in the config document.
    public var language: LanguagePreference
    /// Whether the one-time first-run offer to import pinned apps / position / auto-hide from
    /// the native Dock has been answered (or skipped). Fresh documents start false; legacy
    /// documents without the key default to true so upgrades never re-prompt existing users.
    public var nativeDockImportOffered: Bool

    public init(
        hotkey: HotkeyConfig = .defaultHotkey,
        launchAtLogin: Bool = false,
        showMenuBarIcon: Bool = true,
        fullscreenMode: FullscreenMode = .auto,
        experimentalBadgesEnabled: Bool = false,
        nativeDockDeepHide: Bool = false,
        docksVisible: Bool = true,
        windowAvoidanceEnabled: Bool = true,
        showBackgroundApps: Bool = true,
        language: LanguagePreference = .system,
        nativeDockImportOffered: Bool = false
    ) {
        self.hotkey = hotkey
        self.launchAtLogin = launchAtLogin
        self.showMenuBarIcon = showMenuBarIcon
        self.fullscreenMode = fullscreenMode
        self.experimentalBadgesEnabled = experimentalBadgesEnabled
        self.nativeDockDeepHide = nativeDockDeepHide
        self.docksVisible = docksVisible
        self.windowAvoidanceEnabled = windowAvoidanceEnabled
        self.showBackgroundApps = showBackgroundApps
        self.language = language
        self.nativeDockImportOffered = nativeDockImportOffered
    }

    private enum CodingKeys: String, CodingKey {
        case hotkey, launchAtLogin, showMenuBarIcon, fullscreenMode
        case experimentalBadgesEnabled, nativeDockDeepHide, docksVisible, windowAvoidanceEnabled
        case showBackgroundApps, language, nativeDockImportOffered
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            hotkey: try c.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? .defaultHotkey,
            launchAtLogin: try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false,
            showMenuBarIcon: try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true,
            fullscreenMode: try c.decodeIfPresent(FullscreenMode.self, forKey: .fullscreenMode) ?? .auto,
            experimentalBadgesEnabled: try c.decodeIfPresent(Bool.self, forKey: .experimentalBadgesEnabled) ?? false,
            nativeDockDeepHide: try c.decodeIfPresent(Bool.self, forKey: .nativeDockDeepHide) ?? false,
            docksVisible: try c.decodeIfPresent(Bool.self, forKey: .docksVisible) ?? true,
            windowAvoidanceEnabled: try c.decodeIfPresent(Bool.self, forKey: .windowAvoidanceEnabled) ?? true,
            showBackgroundApps: try c.decodeIfPresent(Bool.self, forKey: .showBackgroundApps) ?? true,
            // Missing/unknown legacy values follow the system language (whose fallback is English).
            language: (try? c.decodeIfPresent(LanguagePreference.self, forKey: .language)) ?? .system,
            nativeDockImportOffered: try c.decodeIfPresent(Bool.self, forKey: .nativeDockImportOffered) ?? true
        )
    }
}

// MARK: - Root document

public struct ConfigDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var settings: GlobalSettings
    public var library: AppLibrary
    public var displays: [String: DisplayProfile]

    public init(
        schemaVersion: Int = ConfigDocument.currentSchemaVersion,
        settings: GlobalSettings = GlobalSettings(),
        library: AppLibrary = .empty,
        displays: [String: DisplayProfile] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.library = library
        self.displays = displays
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, settings, library, displays }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        // A document that already exists on disk without a settings object is a legacy/minimal
        // document, not a brand-new first launch: keep the one-time native Dock offer answered.
        settings = try c.decodeIfPresent(GlobalSettings.self, forKey: .settings)
            ?? GlobalSettings(nativeDockImportOffered: true)
        library = try c.decodeIfPresent(AppLibrary.self, forKey: .library) ?? .empty
        displays = try c.decodeIfPresent([String: DisplayProfile].self, forKey: .displays) ?? [:]
    }
}

// MARK: - Validation

public enum ConfigValidator {
    /// Returns a normalized copy: unique edge per display, dangling references removed,
    /// unknown app IDs dropped, schema version set to current.
    public static func normalized(_ document: ConfigDocument) -> ConfigDocument {
        var doc = document
        doc.schemaVersion = ConfigDocument.currentSchemaVersion
        for bundleID in SystemApps.excludedLibraryBundleIDs {
            LibraryOps.removeApp(bundleID, from: &doc.library)
        }
        LibraryOps.normalize(&doc.library)

        for (key, var profile) in doc.displays {
            profile.displayUUID = key
            var seenEdges = Set<Edge>()
            profile.docks = profile.docks.filter { dock in
                guard !seenEdges.contains(dock.edge) else { return false }
                seenEdges.insert(dock.edge)
                return true
            }
            // Keep the stored dock order: it is the order of the dock cards in Settings.
            // Changing one dock's edge must never reorder the other docks' settings.
            for index in profile.docks.indices {
                normalizePinned(&profile.docks[index].pinned, library: doc.library)
            }
            doc.displays[key] = profile
        }
        return doc
    }

    public static func normalizePinned(_ pinned: inout [PinnedItem], library: AppLibrary) {
        var cleaned: [PinnedItem] = []
        var hasLauncher = false
        var hasTrash = false
        for item in pinned {
            switch item {
            case .app(let id):
                if library.apps[id] != nil { cleaned.append(item) }
            case .folder(let id):
                if library.folders[id] != nil { cleaned.append(item) }
            case .launcher:
                if !hasLauncher {
                    hasLauncher = true
                    cleaned.append(item)
                }
            case .trash:
                if !hasTrash {
                    hasTrash = true
                    cleaned.append(item)
                }
            case .separator:
                cleaned.append(item)
            }
        }
        pinned = cleaned
    }
}
