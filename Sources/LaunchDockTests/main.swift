import Foundation
import CoreGraphics
import SQLite3
import ApplicationServices
import LaunchDockCore

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) throws {
    if !condition() {
        throw TestFailure(description: "\(message) [line \(line)]")
    }
}

func equal<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", line: UInt = #line) throws {
    if actual != expected {
        throw TestFailure(description: "\(message.isEmpty ? "value" : message): expected \(expected), got \(actual) [line \(line)]")
    }
}

func tempDirectory(_ label: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("launchdock-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeAppBundle(
    in root: URL,
    vendor: String? = nil,
    name: String,
    bundleID: String,
    background: Bool = false,
    localizations: [String: [String: String]] = [:],
    loctable: [String: [String: String]] = [:]
) {
    var parent = root
    if let vendor {
        parent = root.appendingPathComponent(vendor, isDirectory: true)
    }
    let appURL = parent.appendingPathComponent("\(name).app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let backgroundEntry = background ? "<key>LSUIElement</key><true/>" : ""
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleIdentifier</key><string>\(bundleID)</string>
      <key>CFBundleName</key><string>\(name)</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleShortVersionString</key><string>1.0</string>
      \(backgroundEntry)
    </dict>
    </plist>
    """
    try? plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

    let resources = contents.appendingPathComponent("Resources", isDirectory: true)
    if !localizations.isEmpty || !loctable.isEmpty {
        try? FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    }
    for (tag, strings) in localizations {
        let dir = resources.appendingPathComponent("\(tag).lproj", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: strings, format: .binary, options: 0) {
            try? data.write(to: dir.appendingPathComponent("InfoPlist.strings"))
        }
    }
    if !loctable.isEmpty,
       let data = try? PropertyListSerialization.data(fromPropertyList: loctable, format: .binary, options: 0) {
        try? data.write(to: resources.appendingPathComponent("InfoPlist.loctable"))
    }
}

func makeSQLite(at url: URL, sql: String) throws {
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK else {
        throw TestFailure(description: "failed to create sqlite fixture")
    }
    defer { sqlite3_close(db) }
    if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
        throw TestFailure(description: "sqlite fixture error: \(message)")
    }
}

func makeApp(_ id: String, name: String? = nil, isMissing: Bool = false) -> AppItem {
    AppItem(bundleID: id, name: name ?? id, path: "/Applications/\(id).app", isSystem: false, isMissing: isMissing)
}

/// Simulated `com.apple.dock` domain, backup file and helper commands.
final class FakeDeepDockBackend {
    enum BackupFile {
        case missing
        case data(Data)
        case unreadable
    }

    var domain: [String: Any] = [:]
    var backupFile: BackupFile = .missing
    var failWriteBackup = false
    var failRemoveBackup = false
    var failingCommands: [String: (status: Int32, output: String)] = [:]
    var failOnOccurrence: [String: Set<Int>] = [:]
    private(set) var commands: [[String]] = []
    private(set) var commandCounts: [String: Int] = [:]

    func makeDependencies() -> DeepDockHiderEngine.Dependencies {
        DeepDockHiderEngine.Dependencies(
            readDomain: { self.domain },
            readBackupData: {
                switch self.backupFile {
                case .missing:
                    return nil
                case .data(let data):
                    return data
                case .unreadable:
                    throw NSError(domain: "fake", code: 5, userInfo: [NSLocalizedDescriptionKey: "read denied"])
                }
            },
            writeBackupData: { data in
                if self.failWriteBackup {
                    throw NSError(domain: "fake", code: 6, userInfo: [NSLocalizedDescriptionKey: "disk full"])
                }
                self.backupFile = .data(data)
            },
            removeBackupData: {
                if self.failRemoveBackup {
                    throw NSError(domain: "fake", code: 7, userInfo: [NSLocalizedDescriptionKey: "remove denied"])
                }
                self.backupFile = .missing
            },
            runCommand: { path, arguments in
                self.commands.append([path] + arguments)
                let key: String
                if path == "/usr/bin/killall" {
                    key = "killall"
                } else {
                    key = "\(arguments.first ?? ""):\(arguments.count > 2 ? arguments[2] : "")"
                }
                let count = (self.commandCounts[key] ?? 0) + 1
                self.commandCounts[key] = count
                if let failure = self.failingCommands[key],
                   self.failOnOccurrence[key]?.contains(count) ?? true {
                    return failure
                }
                if arguments.first == "write", arguments.count >= 5 {
                    let name = arguments[2]
                    let flag = arguments[3]
                    let raw = arguments[4]
                    if flag == "-bool" {
                        self.domain[name] = (raw == "true")
                    } else if flag == "-float" {
                        self.domain[name] = Double(raw)
                    }
                    return (0, "")
                }
                if arguments.first == "delete", arguments.count >= 3 {
                    let name = arguments[2]
                    if self.domain[name] != nil {
                        self.domain.removeValue(forKey: name)
                        return (0, "")
                    }
                    return (1, "Error: Could not find key '\(name)' in domain '\(arguments[1])'.\nDefaults have not been changed.\n")
                }
                return (0, "")
            }
        )
    }
}

let coreTests: [(String, () throws -> Void)] = [

    // MARK: ConfigStore

    ("config.defaultLoadIsEmptyDocument", {
        let dir = tempDirectory("config-default")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(directory: dir)
        let doc = store.load()
        try equal(doc.schemaVersion, ConfigDocument.currentSchemaVersion)
        try check(doc.library.pages == [[]], "default library has one empty page")
        try equal(store.lastLoadIssue, .none)
        try check(!FileManager.default.fileExists(atPath: store.configURL.path), "load does not create a file")
    }),

    ("config.saveLoadRoundTripAndBackups", {
        let dir = tempDirectory("config-roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(directory: dir, backupsToKeep: 3)
        var doc = ConfigDocument()
        doc.settings.fullscreenMode = .edgeOnly
        doc.library.apps["com.example.a"] = makeApp("com.example.a", name: "A")
        doc.library.pages = [[.app("com.example.a")]]
        let dock = DockConfig(edge: .left, pinned: [.launcher, .app("com.example.a")], appearance: DockAppearance(iconSize: 56, edgeMargin: 12))
        doc.displays["display-1"] = DisplayProfile(displayUUID: "display-1", displayName: "Main", docks: [dock])
        try store.save(doc, now: Date(timeIntervalSince1970: 1_800_000_000))
        try check(FileManager.default.fileExists(atPath: store.configURL.path), "config.json written")
        let loaded = store.load()
        try equal(loaded.settings.fullscreenMode, .edgeOnly)
        try equal(loaded.displays["display-1"]?.docks.first?.appearance.edgeMargin, 12)
        try equal(loaded.library.pages, [[.app("com.example.a")]])

        for index in 1...6 {
            try store.save(doc, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 2))
        }
        try equal(store.backupURLs().count, 3, "backup rotation keeps only backupsToKeep")
        let raw = try String(contentsOf: store.configURL, encoding: .utf8)
        try check(raw.contains("\"schemaVersion\""), "saved JSON has schemaVersion")
        try check(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("config.json.tmp").path), "no temp file left behind")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".tmp-") }
        try check(leftovers.isEmpty, "no temporary config files left behind")
    }),

    ("config.behaviorAutoHideDefaultsOnAndPersistsFalse", {
        let legacy = "{\"hideInFullscreen\": false, \"revealDelay\": 0.1, \"hideDelay\": 0.5, \"showRunningIndicators\": true, \"showBadges\": false}"
        let decoded = try JSONDecoder().decode(DockBehavior.self, from: Data(legacy.utf8))
        try equal(decoded.autoHide, true, "legacy behavior without autoHide defaults to on")
        try equal(DockBehavior().autoHide, true, "new docks default to auto-hide")

        let behavior = DockBehavior(autoHide: false)
        let data = try JSONEncoder().encode(behavior)
        let roundTrip = try JSONDecoder().decode(DockBehavior.self, from: data)
        try equal(roundTrip.autoHide, false, "explicitly disabled auto-hide persists")
    }),

    ("config.dockAppearanceSizeDefaultsClampAndDecodeLegacy", {
        let defaults = DockAppearance()
        try equal(defaults.iconSize, 48)
        try equal(defaults.spacing, 10)
        try equal(defaults.stripHeight, 76)
        try equal(defaults.panelWidth, 580)
        try equal(defaults.panelHeight, 440)
        try equal(defaults.panelIconSize, 58)
        try equal(defaults.panelSpacing, 12)

        // Legacy config documents only stored the strip's icon size, spacing, labels and margin.
        let legacy = "{\"iconSize\": 56, \"spacing\": 14, \"showLabels\": true, \"edgeMargin\": 12}"
        let decoded = try JSONDecoder().decode(DockAppearance.self, from: Data(legacy.utf8))
        try equal(decoded.iconSize, 56)
        try equal(decoded.spacing, 14)
        try equal(decoded.showLabels, true)
        try equal(decoded.edgeMargin, 12)
        try equal(decoded.stripHeight, 76, "legacy appearance falls back to the default strip height")
        try equal(decoded.panelWidth, 580, "legacy appearance falls back to the default panel width")
        try equal(decoded.panelHeight, 440, "legacy appearance keeps the default panel height")
        try equal(decoded.panelIconSize, 58, "legacy appearance keeps the default grid icon size")
        try equal(decoded.panelSpacing, 12, "legacy appearance keeps the default grid spacing")

        let clamped = DockAppearance(
            iconSize: 999,
            spacing: -5,
            stripHeight: 999,
            panelWidth: 10,
            panelHeight: 5000,
            panelIconSize: 1,
            panelSpacing: 100
        )
        try equal(clamped.iconSize, 96)
        try equal(clamped.spacing, 0)
        try equal(clamped.stripHeight, 160)
        try equal(clamped.panelWidth, 280)
        try equal(clamped.panelHeight, 900)
        try equal(clamped.panelIconSize, 28)
        try equal(clamped.panelSpacing, 40)
        let tiny = DockAppearance(stripHeight: 1, panelHeight: 1)
        try equal(tiny.stripHeight, 64, "strip height keeps a 64pt floor")
        try equal(tiny.panelHeight, 180, "panel height keeps a floor")

        let custom = DockAppearance(
            iconSize: 52,
            spacing: 16,
            stripHeight: 104,
            panelWidth: 680,
            panelHeight: 520,
            panelIconSize: 70,
            panelSpacing: 20
        )
        let roundTrip = try JSONDecoder().decode(DockAppearance.self, from: try JSONEncoder().encode(custom))
        try equal(roundTrip, custom, "custom appearance sizes round-trip through JSON")
    }),

    ("config.minimizedWindowMirroringDefaultsOffAndPersistsPerDock", {
        let legacy = "{\"hideInFullscreen\": false, \"revealDelay\": 0.1, \"hideDelay\": 0.5, \"showRunningIndicators\": true, \"showBadges\": false}"
        let decoded = try JSONDecoder().decode(DockBehavior.self, from: Data(legacy.utf8))
        try equal(decoded.showMinimizedWindows, false, "legacy behavior without showMinimizedWindows defaults off")
        try equal(DockBehavior().showMinimizedWindows, false, "new docks default mirroring off")

        let mirrored = DockConfig(edge: .left, behavior: DockBehavior(showMinimizedWindows: true))
        let plain = DockConfig(edge: .right, behavior: DockBehavior(showMinimizedWindows: false))
        var doc = ConfigDocument()
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [mirrored, plain])
        let data = try JSONEncoder().encode(doc)
        let reloaded = ConfigValidator.normalized(try JSONDecoder().decode(ConfigDocument.self, from: data))
        try equal(reloaded.displays["d"]?.docks.map(\.behavior.showMinimizedWindows), [true, false], "mirroring is stored per dock")
    }),

    ("config.badgeMasterToggleTurnsOnEveryDockAndKeepsPerDockOptOut", {
        var doc = ConfigDocument()
        doc.library.apps["a"] = makeApp("a")
        doc.displays["d1"] = DisplayProfile(displayUUID: "d1", docks: [
            DockConfig(edge: .left, pinned: [.launcher, .app("a")]),
            DockConfig(edge: .right, pinned: [.launcher])
        ])
        doc.displays["d2"] = DisplayProfile(displayUUID: "d2", docks: [
            DockConfig(edge: .bottom, pinned: [.launcher])
        ])
        try equal(doc.displays["d1"]?.docks.map(\.behavior.showBadges), [false, false])

        // Turning the experimental master switch on makes every existing dock show badges.
        BadgePolicy.applyMasterToggle(true, to: &doc)
        try equal(doc.settings.experimentalBadgesEnabled, true)
        try equal(doc.displays["d1"]?.docks.map(\.behavior.showBadges), [true, true], "master toggle turns every dock on")
        try equal(doc.displays["d2"]?.docks.map(\.behavior.showBadges), [true], "other displays are included too")

        // A single dock can still opt out while the master switch is on. Turning the master
        // off (or a new dock being added) must not erase that per-dock choice, and turning
        // the master back on restores the all-on state.
        doc.displays["d1"]?.docks[1].behavior.showBadges = false
        BadgePolicy.applyMasterToggle(false, to: &doc)
        try equal(doc.settings.experimentalBadgesEnabled, false)
        try equal(doc.displays["d1"]?.docks.map(\.behavior.showBadges), [true, false], "master off keeps per-dock switches")
        BadgePolicy.applyMasterToggle(true, to: &doc)
        try equal(doc.displays["d1"]?.docks.map(\.behavior.showBadges), [true, true], "master back on turns every dock on again")

        try equal(BadgePolicy.defaultShowBadges(masterEnabled: false), false, "new docks start off when the master is off")
        try equal(BadgePolicy.defaultShowBadges(masterEnabled: true), true, "new docks inherit an enabled master switch")
    }),

    ("dragPayload.roundTripsOverPrivateNonTextType", {
        let payload = "launchdock-app:com.example.a:-"
        let provider = LaunchDockDragPayload.provider(for: payload)
        try check(provider.registeredTypeIdentifiers.contains(LaunchDockDragPayload.typeIdentifier), "provider registers the private LaunchDock drag type")
        try check(provider.registeredTypeIdentifiers.allSatisfy { !$0.contains("text") && !$0.contains("data") }, "the private drag type must not look like text/data to Finder")

        // A real drag hands the destination a provider backed by pasteboard bytes. The
        // payload must be raw UTF-8 there: an NSString item under a custom UTI is archived
        // into a keyed-archive plist, which silently breaks every provider-reading drop target.
        var rawData: Data?
        provider.loadDataRepresentation(forTypeIdentifier: LaunchDockDragPayload.typeIdentifier) { data, _ in
            rawData = data
        }
        let dataDeadline = Date().addingTimeInterval(2)
        while rawData == nil && Date() < dataDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        try check(rawData == Data(payload.utf8), "provider vends the payload as raw UTF-8 data")

        var loaded: String?
        LaunchDockDragPayload.load(from: [provider]) { loaded = $0 }
        let deadline = Date().addingTimeInterval(2)
        while loaded == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        try equal(loaded, payload, "private drag payload round-trips")

        var ignored = false
        let foreign = NSItemProvider(object: "plain text" as NSString)
        LaunchDockDragPayload.load(from: [foreign]) { _ in ignored = true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        try check(!ignored, "foreign text drags are ignored by LaunchDock drop targets")
    }),

    ("hoverPlacement.anchorsBubbleLikeSystemDockAndClamps", {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let icon = CGRect(x: 100, y: 100, width: 48, height: 48)
        let label = CGSize(width: 60, height: 26)
        let bottom = HoverLabelPlacement.frame(labelSize: label, iconFrame: icon, screenFrame: screen, edge: .bottom)
        try equal(bottom, CGRect(x: 94, y: 154, width: 60, height: 26), "bottom dock shows the name above the icon")
        let top = HoverLabelPlacement.frame(labelSize: label, iconFrame: icon, screenFrame: screen, edge: .top)
        try equal(top, CGRect(x: 94, y: 68, width: 60, height: 26), "top dock shows the name below the icon")
        let left = HoverLabelPlacement.frame(labelSize: label, iconFrame: icon, screenFrame: screen, edge: .left)
        try equal(left, CGRect(x: 154, y: 111, width: 60, height: 26), "left dock shows the name beside the icon")
        let right = HoverLabelPlacement.frame(labelSize: label, iconFrame: icon, screenFrame: screen, edge: .right)
        try equal(right, CGRect(x: 34, y: 111, width: 60, height: 26), "right dock shows the name on the other side")
        // Screen-edge clamping keeps the bubble fully on screen on its free axis.
        let edgeIcon = CGRect(x: 2, y: 40, width: 48, height: 48)
        try equal(HoverLabelPlacement.frame(labelSize: label, iconFrame: edgeIcon, screenFrame: screen, edge: .bottom).minX, 8)
        try equal(HoverLabelPlacement.frame(labelSize: label, iconFrame: edgeIcon, screenFrame: screen, edge: .top).minX, 8)
        let lowIcon = CGRect(x: 40, y: -10, width: 48, height: 48)
        try equal(HoverLabelPlacement.frame(labelSize: label, iconFrame: lowIcon, screenFrame: screen, edge: .left).minY, 8)
        try equal(HoverLabelPlacement.frame(labelSize: label, iconFrame: lowIcon, screenFrame: screen, edge: .right).minY, 8)
    }),

    ("config.normalizationRemovesNativeSystemLauncherFromExistingConfigs", {
        let launcher = SystemApps.nativeLauncherBundleID
        let folderID = UUID()
        var doc = ConfigDocument()
        doc.library.apps[launcher] = makeApp(launcher, name: "App")
        doc.library.apps["com.example.a"] = makeApp("com.example.a")
        doc.library.apps["com.example.b"] = makeApp("com.example.b")
        doc.library.pages = [[.app(launcher), .app("com.example.a"), .folder(folderID)]]
        doc.library.folders[folderID] = AppFolder(id: folderID, name: "F", appIDs: [launcher, "com.example.b"])
        doc.library.pinnedTopApps = [launcher, "com.example.a"]
        doc.library.hidden = [launcher]
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(edge: .bottom, pinned: [.launcher, .app(launcher), .app("com.example.a")])
        ])

        let normalized = ConfigValidator.normalized(doc)
        try equal(normalized.library.apps[launcher], nil, "the native launcher leaves the app library")
        try check(normalized.library.apps["com.example.a"] != nil, "other library apps stay")
        let pageApps = normalized.library.pages.flatMap { $0 }.compactMap { node -> String? in
            if case .app(let id) = node { return id }
            return nil
        }
        try check(!pageApps.contains(launcher), "pages no longer reference the native launcher")
        try equal(normalized.library.pinnedTopApps, ["com.example.a"], "top pins drop the native launcher")
        try check(!normalized.library.hidden.contains(launcher), "hidden set drops the native launcher")
        try equal(normalized.library.folders[folderID]?.appIDs, ["com.example.b"], "folders drop the native launcher")
        try equal(normalized.displays["d"]?.docks.first?.pinned, [.launcher, .app("com.example.a")], "dock pins drop the native launcher")
    }),

    ("config.normalizationPreservesDockOrderWhenAnEdgeChanges", {
        let firstID = UUID()
        let secondID = UUID()
        var doc = ConfigDocument()
        doc.library.apps["a"] = makeApp("a")
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(id: firstID, edge: .left, pinned: [.launcher, .app("a")], behavior: DockBehavior(showMinimizedWindows: true)),
            DockConfig(id: secondID, edge: .right, pinned: [.launcher])
        ])
        // Settings: the first (upper) dock card changes its edge from left to bottom.
        // Edge order sorts right before bottom; the dock array must keep its stored order anyway.
        var edited = doc
        edited.displays["d"]?.docks[0].edge = .bottom
        let normalized = ConfigValidator.normalized(edited)
        try equal(normalized.displays["d"]?.docks.map(\.id), [firstID, secondID], "changing an edge must not move dock cards")
        try equal(normalized.displays["d"]?.docks.map(\.edge), [.bottom, .right], "edited dock stays first despite edge ordering")
        try equal(normalized.displays["d"]?.docks.map(\.behavior.showMinimizedWindows), [true, false])

        let data = try JSONEncoder().encode(normalized)
        let reloaded = ConfigValidator.normalized(try JSONDecoder().decode(ConfigDocument.self, from: data))
        try equal(reloaded.displays["d"]?.docks.map(\.id), [firstID, secondID], "saved order survives a reload")
        try equal(reloaded.displays["d"]?.docks.map(\.edge), [.bottom, .right])
    }),

    ("minimizedWindows.trackerKeepsWindowIdentityAcrossTitleCollisions", {
        var tracker = MinimizedWindowTracker<Int>()
        let reportA = MinimizedWindowCandidate(element: 11, pid: 100, bundleID: "com.example.editor", appName: "Editor", title: "Report")
        let reportB = MinimizedWindowCandidate(element: 12, pid: 100, bundleID: "com.example.editor", appName: "Editor", title: "Report")
        let first = tracker.update([reportA, reportB], sameElement: ==)
        try equal(first.count, 2)
        try check(first[0].id != first[1].id, "identically titled windows get distinct ids")
        try equal(first.map(\.title), ["Report", "Report"])

        // Reordering the scan (same titles, different positions) keeps each window's own id.
        let reordered = tracker.update([reportB, reportA], sameElement: ==)
        try equal(reordered.map(\.id), [first[1].id, first[0].id], "ids follow window elements, not positions or titles")
        try equal(tracker.element(for: first[0].id), 11)
        try equal(tracker.pid(for: first[0].id), 100, "restore lookup resolves the owning process")
        try equal(tracker.element(for: first[1].id), 12)

        // Close the first window: the survivor keeps its id and the closed window's element is gone.
        let afterClose = tracker.update([reportB], sameElement: ==)
        try equal(afterClose.map(\.id), [first[1].id], "surviving window keeps its id after a same-titled peer closes")
        try equal(tracker.element(for: first[1].id), 12)
        try equal(tracker.element(for: first[0].id), nil)

        let title = tracker.update([
            MinimizedWindowCandidate(element: 21, pid: 200, bundleID: "com.example.a", appName: "Alpha", title: "  Plan\nQ3\tReview  ")
        ], sameElement: ==)
        try equal(title.first?.title, "Plan Q3 Review", "window titles collapse newlines/tabs")
        try equal(title.first?.displayTitle, "Plan Q3 Review")

        let untitled = tracker.update([
            MinimizedWindowCandidate(element: 22, pid: 201, bundleID: "com.example.b", appName: "Beta", title: "   ")
        ], sameElement: ==)
        try equal(untitled.first?.title, "", "blank titles normalize to empty")
        try equal(untitled.first?.displayTitle, "Beta", "untitled windows fall back to the app name")
    }),

    ("config.corruptFileQuarantinedAndDefaultsReturned", {
        let dir = tempDirectory("config-corrupt")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        try "{ this is not json".write(to: store.configURL, atomically: true, encoding: .utf8)
        let doc = store.load(now: Date(timeIntervalSince1970: 1_800_000_100))
        try equal(doc.schemaVersion, ConfigDocument.currentSchemaVersion)
        guard case .corrupt(let quarantined) = store.lastLoadIssue else {
            throw TestFailure(description: "expected corrupt issue, got \(store.lastLoadIssue)")
        }
        try check(FileManager.default.fileExists(atPath: quarantined.path), "corrupt file preserved")
        try check(!FileManager.default.fileExists(atPath: store.configURL.path), "corrupt original moved away")
        try check(quarantined.lastPathComponent.hasPrefix("config.corrupt-"), "corrupt file has expected prefix")
    }),

    ("config.migrationFromSchemaZeroAndUnknownKeys", {
        let dir = tempDirectory("config-migrate")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        let json = """
        {
          "schemaVersion": 0,
          "unknownFutureKey": {"hello": "world"},
          "settings": {"fullscreenMode": "alwaysPinned", "unknownSetting": 7},
          "library": {"apps": {}, "folders": {}, "pages": [[]]}
        }
        """
        try json.write(to: store.configURL, atomically: true, encoding: .utf8)
        let doc = store.load()
        try equal(doc.schemaVersion, ConfigDocument.currentSchemaVersion)
        try equal(doc.settings.fullscreenMode, .alwaysPinned)
        try equal(doc.settings.hotkey.keyCode, 49, "missing hotkey falls back to default")
        try equal(doc.settings.experimentalBadgesEnabled, false, "missing badge flag defaults off")
    }),

    ("config.validationDeduplicatesEdgesAndDropsDanglingPins", {
        let dir = tempDirectory("config-validate")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        var doc = ConfigDocument()
        doc.library.apps["a"] = makeApp("a")
        doc.library.pages = [[.app("a")]]
        let orphan = UUID()
        doc.displays["d1"] = DisplayProfile(displayUUID: "wrong-key", docks: [
            DockConfig(edge: .left, pinned: [.app("missing"), .launcher, .folder(orphan), .launcher, .app("a")]),
            DockConfig(edge: .left, pinned: [.launcher]),
            DockConfig(edge: .right, pinned: [.launcher, .app("a"), .separator, .separator])
        ])
        try store.save(doc)
        let loaded = store.load()
        let profile = loaded.displays["d1"]
        try equal(profile?.displayUUID, "d1", "profile key normalized to displayUUID")
        try equal(profile?.docks.count, 2, "duplicate edge removed")
        try equal(profile?.docks.map(\.edge), [.left, .right], "surviving docks keep input order")
        try equal(profile?.docks.first?.pinned, [.launcher, .app("a")], "dangling pins and duplicate launcher removed")
        try equal(profile?.docks.last?.pinned, [.launcher, .app("a"), .separator, .separator], "multiple spacers are preserved in one dock")
    }),

    ("config.newerSchemaIsPreservedNotOverwrittenOnLoad", {
        let dir = tempDirectory("config-future")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        let original = "{\"schemaVersion\": 99, \"future\": true}"
        try original.write(to: store.configURL, atomically: true, encoding: .utf8)
        let doc = store.load()
        try equal(doc.schemaVersion, ConfigDocument.currentSchemaVersion)
        guard case .newerSchema(let version, let preserved) = store.lastLoadIssue else {
            throw TestFailure(description: "expected newerSchema issue, got \(store.lastLoadIssue)")
        }
        try equal(version, 99)
        try check(FileManager.default.fileExists(atPath: preserved.path), "newer config preserved copy exists")
        try equal(try String(contentsOf: preserved, encoding: .utf8), original)
        try check(FileManager.default.fileExists(atPath: store.configURL.path), "original future config left untouched")
    }),

    // MARK: LibraryOps

    ("library.mergeAddsPagesMarksMissingAndRecovers", {
        var library = AppLibrary.empty
        let capacity = AppLibrary.pageCapacity
        let total = capacity + 2
        let scanned = (0..<total).map { ScannedApp(bundleID: "app.\($0)", name: "App \($0)", path: "/Applications/App\($0).app", isSystem: false) }
        let first = LibraryOps.merge(scanned: scanned, into: &library)
        try equal(first.added.count, total)
        try equal(first.newlyMissing.count, 0)
        try equal(library.pages.count, 2, "capacity+2 apps overflow pageCapacity into 2 pages")
        try equal(library.pages[0].count, capacity)
        try equal(library.pages[1].count, 2)

        let kept = Array(scanned.prefix(capacity))
        let second = LibraryOps.merge(
            scanned: kept + [ScannedApp(bundleID: "app.extra", name: "App Extra", path: "/Applications/AppExtra.app", isSystem: false)],
            into: &library
        )
        try equal(second.added, ["app.extra"])
        try equal(Set(second.newlyMissing), Set([capacity, capacity + 1].map { "app.\($0)" }))
        try check(library.apps["app.\(capacity)"]?.isMissing == true, "removed app marked missing")
        try equal(library.pages[1].count, 3, "new app appended to last page (2 missing + 1 new)")

        let third = LibraryOps.merge(scanned: scanned, into: &library)
        try equal(third.newlyMissing, ["app.extra"], "app missing from the new scan is marked missing")
        try check(library.apps["app.\(capacity)"]?.isMissing == false, "reinstalled app no longer missing")
        try check(library.pages.flatMap { $0 }.contains(.app("app.\(capacity)")), "missing app keeps its page reference")
        try check(library.pages.flatMap { $0 }.contains(.app("app.extra")), "newly missing app keeps its page reference")
    }),

    ("library.mergeKeepsInstalledAppsOutsideScanRootsAndHealsThem", {
        let root = tempDirectory("library-outside-roots")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Outside", bundleID: "com.example.outside")
        let outsidePath = root.appendingPathComponent("Outside.app").path

        var library = AppLibrary.empty
        LibraryOps.merge(
            scanned: [ScannedApp(bundleID: "com.example.outside", name: "Outside", path: outsidePath, isSystem: false)],
            into: &library
        )

        // A scan that only covers other roots does not return this app, but its recorded path
        // still exists, so it must stay usable instead of turning into a question-mark tile.
        let otherRoot = tempDirectory("library-other-root")
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        let scan = AppScanner(roots: [otherRoot], systemBundles: []).scan()
        let merged = LibraryOps.merge(scanned: scan, into: &library)
        try equal(merged.newlyMissing, [], "existing app outside scan roots is not missing")
        try equal(library.apps["com.example.outside"]?.isMissing, false)
        try equal(library.apps["com.example.outside"]?.path, outsidePath)

        // Once the bundle is actually gone from disk, the same scan marks it missing.
        try FileManager.default.removeItem(at: URL(fileURLWithPath: outsidePath))
        let gone = LibraryOps.merge(scanned: scan, into: &library)
        try equal(gone.newlyMissing, ["com.example.outside"])
        try equal(library.apps["com.example.outside"]?.isMissing, true)

        // A still-present app recorded as missing recovers even when the scanner does not cover
        // its folder.
        makeAppBundle(in: root, name: "Outside", bundleID: "com.example.outside")
        let healed = LibraryOps.merge(scanned: scan, into: &library)
        try equal(healed.newlyMissing, [])
        try equal(library.apps["com.example.outside"]?.isMissing, false, "installed app recovers from a stale missing flag")
    }),

    ("library.mergeResolvesUnscannedAppsViaLaunchServices", {
        let otherRoot = tempDirectory("library-ls-root")
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        let scan = AppScanner(roots: [otherRoot], systemBundles: []).scan()

        var library = AppLibrary.empty
        library.apps[SystemApps.finderBundleID] = AppItem(
            bundleID: SystemApps.finderBundleID,
            name: "Finder",
            path: "",
            isSystem: true,
            isMissing: true
        )
        let result = LibraryOps.merge(scanned: scan, into: &library)
        try equal(result.newlyMissing, [], "an app LaunchServices resolves is not missing")
        let finder = library.apps[SystemApps.finderBundleID]
        try equal(finder?.isMissing, false, "missing flag clears after LaunchServices resolution")
        try check(finder?.path.isEmpty == false, "resolved path is stored")
        try check(FileManager.default.fileExists(atPath: finder?.path ?? ""), "resolved path exists on disk")
    }),

    ("library.reflowPagesPacksSparsePagesAndSplitsOversized", {
        var library = AppLibrary.empty
        for i in 0..<70 { library.apps["a\(i)"] = makeApp("a\(i)") }
        library.pages = [
            Array(0..<24).map { .app("a\($0)") },
            Array(24..<48).map { .app("a\($0)") },
            Array(48..<70).map { .app("a\($0)") }
        ]
        try equal(LibraryOps.reflowPages(&library, capacity: 45), true, "underfilled pages merged")
        try equal(library.pages.map(\.count), [45, 25], "sparse pages merged to fill capacity; overflow split")
        try equal(library.pages.flatMap { $0 }, (0..<70).map { .app("a\($0)") }, "order preserved")
        try equal(LaunchpadGridMetrics.footerHeight, LaunchpadGridMetrics.shelfHeight, "footer is the dock shelf only (no page dots)")
        try equal(LibraryOps.reflowPages(&library, capacity: 45), false, "idempotent when already packed")
        try equal(LibraryOps.reflowPages(&library, capacity: 30), true, "smaller capacity splits pages")
        try equal(library.pages.map(\.count), [30, 30, 10])
        var empty = AppLibrary.empty
        empty.pages = []
        try equal(LibraryOps.reflowPages(&empty, capacity: 10), true, "empty library normalizes to one page")
        try equal(empty.pages, [[]])
        try equal(LibraryOps.reflowPages(&empty, capacity: 0), false, "capacity clamped to 1 and already packed")
    }),

    ("launchpad.gridMetricsFitPanelSizeAndReflowCapacity", {
        let side = LaunchpadGridMetrics.metrics(for: CGSize(width: 580, height: 1062))
        try equal(side.columns, 5)
        try equal(side.rows, 9)
        try equal(side.capacity, 45, "default left drawer fills 5 × 9 tiles")
        try equal(side.capacity, AppLibrary.pageCapacity, "default page capacity matches the drawer grid")
        let bottom = LaunchpadGridMetrics.metrics(for: CGSize(width: 1800, height: 440))
        try equal(bottom.columns, 16)
        try equal(bottom.rows, 3)
        try equal(bottom.capacity, 48)
        let tiny = LaunchpadGridMetrics.metrics(for: CGSize(width: 120, height: 120))
        try equal(tiny.columns, 1, "never collapses to zero columns")
        try equal(tiny.rows, 1, "never collapses to zero rows")
        try check(tiny.capacity >= 1, "tiny grid still has one slot")
        try check(side.gridHeight > 0, "grid has positive height")
        try check(LaunchpadGridMetrics.metrics(for: .zero).capacity >= 1, "zero size stays safe")
    }),

    ("launchpad.gridMetricsHonorCustomIconSizeAndSpacing", {
        let defaultMetrics = LaunchpadGridMetrics.metrics(for: CGSize(width: 580, height: 1062))
        try equal(defaultMetrics.iconSize, 58)
        try equal(defaultMetrics.tileWidth, 96)
        try equal(defaultMetrics.tileHeight, 82)
        try equal(defaultMetrics.columnSpacing, 12)
        try equal(defaultMetrics.rowSpacing, 14)
        try equal(defaultMetrics.columns, 5)
        try equal(defaultMetrics.rows, 9)

        let large = LaunchpadGridMetrics.metrics(for: CGSize(width: 580, height: 1062), iconSize: 80, spacing: 20)
        try equal(large.iconSize, 80)
        try equal(large.tileWidth, 118, "tile width follows the icon size")
        try equal(large.tileHeight, 104, "tile height follows the icon size")
        try equal(large.columnSpacing, 20)
        try equal(large.rowSpacing, 22, "row gaps stay 2pt larger than column gaps")
        try equal(large.columns, 4, "larger tiles and gaps reduce the column count")
        try equal(large.rows, 7, "larger tiles and gaps reduce the row count")

        let small = LaunchpadGridMetrics.metrics(for: CGSize(width: 580, height: 1062), iconSize: 40, spacing: 4)
        try equal(small.tileWidth, 96, "tile width never drops below the legible 96pt floor")
        try equal(small.tileHeight, 64)
        try equal(small.columns, 5)
        try equal(small.rows, 13, "smaller tiles fit more rows")

        // Drag-and-drop geometry must follow the custom metrics too.
        let geometry = LibraryGridGeometry(metrics: large, containerWidth: 500, verticalInset: 4)
        let first = geometry.tileRect(at: 0)
        let second = geometry.tileRect(at: 1)
        try equal(second.minX - first.maxX, 20, "column spacing follows the custom grid spacing")
        let below = geometry.tileRect(at: large.columns)
        try equal(below.minY - first.maxY, 22, "row spacing follows the custom grid spacing")
        try equal(first.width, large.tileWidth)
        try equal(first.height, large.tileHeight)
    }),

    ("library.combineCreatesFolderAndDropsIntoExistingFolder", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c", "d"] { library.apps[id] = makeApp(id) }
        library.pages = [[.app("a"), .app("b"), .app("c"), .app("d")]]

        let folderID = try LibraryOps.combineApp(appID: "c", with: "b", in: &library)
        try check(folderID != nil, "folder created")
        try equal(library.pages, [[.app("a"), .folder(folderID!), .app("d")]])
        try equal(LibraryOps.flattenedNodes(in: library), [
            FlatLibraryNode(node: .app("a"), pageIndex: 0),
            FlatLibraryNode(node: .folder(folderID!), pageIndex: 0),
            FlatLibraryNode(node: .app("d"), pageIndex: 0)
        ], "flat scroll order matches stored page order with page indices preserved")
        try equal(library.folders[folderID!]?.appIDs, ["b", "c"])

        let sameFolder = try LibraryOps.combineApp(appID: "d", with: "c", in: &library)
        try equal(sameFolder, folderID, "dropping onto an app inside a folder adds to that folder")
        try equal(library.folders[folderID!]?.appIDs, ["b", "c", "d"])
        try equal(library.pages, [[.app("a"), .folder(folderID!)]])

        try check(LibraryOps.combineApp(appID: "a", with: "a", in: &library) == nil, "combining with itself is rejected")
        try check(LibraryOps.combineApp(appID: "missing", with: "a", in: &library) == nil, "unknown app rejected")
    }),

    ("library.removeFromFolderAndDissolveFolder", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c"] { library.apps[id] = makeApp(id) }
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "工具", appIDs: ["b", "c"])
        library.pages = [[.app("a"), .folder(folderID)]]

        try check(LibraryOps.removeAppFromFolder(appID: "b", folderID: folderID, in: &library), "remove b")
        try equal(library.folders[folderID]?.appIDs, ["c"])
        try equal(library.pages, [[.app("a"), .folder(folderID), .app("b")]], "app placed back on folder's page")

        try check(LibraryOps.removeAppFromFolder(appID: "c", folderID: folderID, in: &library), "remove last app")
        try check(library.folders[folderID] == nil, "empty folder removed")
        try equal(library.pages, [[.app("a"), .app("b"), .app("c")]], "empty folder node removed, app appended")

        // Dissolve a folder with two apps: node replaced in place by apps.
        let folder2 = UUID()
        library.folders[folder2] = AppFolder(id: folder2, name: "设计", appIDs: ["a", "b"])
        library.pages = [[.folder(folder2), .app("c")]]
        try check(LibraryOps.dissolveFolder(folder2, in: &library), "dissolve")
        try equal(library.pages, [[.app("a"), .app("b"), .app("c")]])
        try check(library.folders[folder2] == nil, "folder deleted after dissolve")
    }),

    ("library.flattenedNodesSpanPagesInReadingOrder", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c"] { library.apps[id] = makeApp(id) }
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "Tools", appIDs: ["c"])
        library.pages = [[.app("a"), .app("b")], [.folder(folderID)], []]
        try equal(LibraryOps.flattenedNodes(in: library), [
            FlatLibraryNode(node: .app("a"), pageIndex: 0),
            FlatLibraryNode(node: .app("b"), pageIndex: 0),
            FlatLibraryNode(node: .folder(folderID), pageIndex: 1)
        ], "pages flatten continuously without empty separators")
        try equal(LibraryOps.flattenedNodes(in: .empty), [], "empty library has no nodes")
    }),

    ("pins.reorderTakesTargetSlotIncludingSpacers", {
        var pins: [PinnedItem] = [.launcher, .app("a"), .separator, .app("b"), .separator]
        try check(PinnedReorder.move(&pins, from: 1, to: 3), "app moved to target slot")
        try equal(pins, [.launcher, .separator, .app("b"), .app("a"), .separator])
        try check(PinnedReorder.move(&pins, from: 4, to: 1), "separator moved to target slot")
        try equal(pins, [.launcher, .separator, .separator, .app("b"), .app("a")])
        try check(PinnedReorder.move(&pins, from: 0, to: 4), "first item can move to the last slot")
        try equal(pins.last, .launcher)
        try check(!PinnedReorder.move(&pins, from: 2, to: 2), "self drop is a no-op")
        try check(!PinnedReorder.move(&pins, from: 0, to: 9), "out-of-range target rejected")
        try check(!PinnedReorder.move(&pins, from: -1, to: 0), "out-of-range source rejected")
        var single: [PinnedItem] = [.launcher]
        try check(!PinnedReorder.move(&single, from: 0, to: 0), "single-item strip cannot reorder")
        try equal(PinnedReorder.destinationIndex(source: 0, target: 2, count: 5), 2)
        try check(PinnedReorder.destinationIndex(source: 2, target: 2, count: 5) == nil, "self-drop has no destination")
    }),

    ("library.reorderAndMoveAcrossPages", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c", "d"] { library.apps[id] = makeApp(id) }
        library.pages = [[.app("a"), .app("b")], [.app("c"), .app("d")]]

        try check(LibraryOps.moveTopLevelNode(.app("a"), beforeOrAfter: .app("b"), after: true, in: &library), "move within page")
        try equal(library.pages[0], [.app("b"), .app("a")])

        try check(LibraryOps.moveTopLevelNode(.app("a"), beforeOrAfter: .app("d"), after: false, in: &library), "move across pages")
        try equal(library.pages[0], [.app("b")])
        try equal(library.pages[1], [.app("c"), .app("a"), .app("d")])

        try check(LibraryOps.moveApp("b", toPage: 1, index: 0, in: &library), "move app by page/index")
        try equal(library.pages, [[.app("b"), .app("c"), .app("a"), .app("d")]], "emptied source page collapses after moving b to the front of the target page")
        try check(LibraryOps.moveApp("d", toPage: 0, index: 1, in: &library), "move back to an explicit page/index")
        try equal(library.pages, [[.app("b"), .app("d"), .app("c"), .app("a")]])

        try check(!LibraryOps.moveTopLevelNode(.app("a"), beforeOrAfter: .app("a"), after: true, in: &library), "self move rejected")
    }),

    ("library.moveToFlatIndexReordersAcrossPagesAndFolders", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c", "d", "e"] { library.apps[id] = makeApp(id) }
        library.pages = [[.app("a"), .app("b")], [.app("c"), .app("d")]]

        // Moving the first item across pages inserts before the target node, not at a stale index.
        try check(LibraryOps.moveNodeToFlatIndex(.app("a"), flatIndex: 3, in: &library), "move a before d")
        try equal(library.pages, [[.app("b")], [.app("c"), .app("a"), .app("d")]], "a inserted before d across pages")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("b"), .app("c"), .app("a"), .app("d")])

        // Moving backwards to the front.
        try check(LibraryOps.moveNodeToFlatIndex(.app("d"), flatIndex: 0, in: &library), "move d to front")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("d"), .app("b"), .app("c"), .app("a")])

        // Dropping on the boundary directly before/after itself is a no-op.
        try check(!LibraryOps.moveNodeToFlatIndex(.app("d"), flatIndex: 0, in: &library), "before self rejected")
        try check(!LibraryOps.moveNodeToFlatIndex(.app("d"), flatIndex: 1, in: &library), "after self rejected")
        try check(!LibraryOps.moveNodeToFlatIndex(.app("a"), flatIndex: 4, in: &library), "end boundary after last item rejected")

        // Appending to the end.
        try check(LibraryOps.moveNodeToFlatIndex(.app("b"), flatIndex: 99, in: &library), "out-of-range boundary clamps to end")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("d"), .app("c"), .app("a"), .app("b")])

        // Moving an app out of a folder by flattened boundary.
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "Tools", appIDs: ["b", "e"])
        library.pages = [[.app("c"), .folder(folderID), .app("d")]]
        library.apps["e"] = library.apps["e"] ?? makeApp("e")
        try check(LibraryOps.moveNodeToFlatIndex(.app("e"), flatIndex: 0, in: &library), "move e out of folder to front")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("e"), .app("c"), .folder(folderID), .app("d")], "e placed before c, folder kept")
        try equal(library.folders[folderID]?.appIDs, ["b"])

        // Moving the sole app out of a folder removes the now-empty folder in place.
        let singleFolder = UUID()
        library.folders[singleFolder] = AppFolder(id: singleFolder, name: "Solo", appIDs: ["b"])
        library.pages = [[.app("c"), .folder(singleFolder), .app("d")]]
        try check(LibraryOps.moveNodeToFlatIndex(.app("b"), flatIndex: 0, in: &library), "move sole app out")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("b"), .app("c"), .app("d")], "empty folder removed, app at front")
        try check(library.folders[singleFolder] == nil, "empty folder cleaned up")

        // Reordering a folder node itself.
        let moveFolder = UUID()
        library.folders[moveFolder] = AppFolder(id: moveFolder, name: "Move", appIDs: ["b"])
        library.pages = [[.folder(moveFolder), .app("c"), .app("d")]]
        try check(LibraryOps.moveNodeToFlatIndex(.folder(moveFolder), flatIndex: 3, in: &library), "move folder to end")
        try equal(LibraryOps.flattenedNodes(in: library).map(\.node), [.app("c"), .app("d"), .folder(moveFolder)])
        try check(!LibraryOps.moveNodeToFlatIndex(.app("missing"), flatIndex: 0, in: &library), "unknown app rejected")
    }),

    ("library.gridDropResolvesInsertFolderAndEndByPointer", {
        let metrics = LaunchpadGridMetrics.metrics(for: CGSize(width: 468, height: 400))
        try equal(metrics.columns, 4)
        let width = CGFloat(4 * LaunchpadGridMetrics.tileWidth + 3 * LaunchpadGridMetrics.columnSpacing)
        let geometry = LibraryGridGeometry(metrics: metrics, containerWidth: width, verticalInset: 4)
        try equal(geometry.leadingX, 0)
        try equal(geometry.tileRect(at: 1).minX, LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing)

        var library = AppLibrary.empty
        for id in ["a", "b", "c", "d", "e"] { library.apps[id] = makeApp(id) }
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "Tools", appIDs: ["f"])
        library.apps["f"] = makeApp("f")
        library.pages = [[.app("a"), .app("b"), .app("c"), .folder(folderID), .app("d"), .app("e")]]
        let nodes = LibraryOps.flattenedNodes(in: library)
        // Columns 4, tileWidth 96, spacing 12, row pitch 96, vertical inset 4.
        let row0MidY = CGFloat(4) + LaunchpadGridMetrics.tileHeight / 2
        let row1MidY = row0MidY + LaunchpadGridMetrics.tileHeight + LaunchpadGridMetrics.rowSpacing
        let col1MidX = LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing + LaunchpadGridMetrics.tileWidth / 2

        try equal(geometry.insertionIndex(at: CGPoint(x: 102, y: row0MidY), itemCount: nodes.count), 1, "gap between first two tiles inserts at 1")
        try equal(geometry.insertionIndex(at: CGPoint(x: 5, y: row0MidY), itemCount: nodes.count), 0, "left margin inserts at 0")
        try equal(geometry.insertionIndex(at: CGPoint(x: 10, y: row1MidY), itemCount: nodes.count), 4, "left side of row 1 inserts at the start of the second row")
        try equal(geometry.insertionIndex(at: CGPoint(x: col1MidX, y: 300), itemCount: nodes.count), nodes.count, "empty space below the grid appends")

        // Center of an app tile combines into a folder; edges insert before/after.
        try equal(
            geometry.resolve(location: CGPoint(x: col1MidX, y: row0MidY), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .combineWithApp(appID: "b")
        )
        let tile1Left = CGFloat(LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing) + 4
        try equal(
            geometry.resolve(location: CGPoint(x: tile1Left, y: row0MidY), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .insert(flatIndex: 1),
            "left edge of b inserts before b"
        )
        let tile1Right = CGFloat(LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing) + LaunchpadGridMetrics.tileWidth - 4
        try equal(
            geometry.resolve(location: CGPoint(x: tile1Right, y: row0MidY), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .insert(flatIndex: 2),
            "right edge of b inserts after b"
        )

        // Folder tile: center adds to the folder; edge reorders; dropping into its own folder is a no-op.
        let folderMidX = 3 * (LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing) + LaunchpadGridMetrics.tileWidth / 2
        try equal(
            geometry.resolve(location: CGPoint(x: folderMidX, y: row0MidY), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .addToFolder(folderID: folderID)
        )
        let folderLeft = 3 * (LaunchpadGridMetrics.tileWidth + LaunchpadGridMetrics.columnSpacing) + 4
        try equal(
            geometry.resolve(location: CGPoint(x: folderLeft, y: row0MidY), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .insert(flatIndex: 3)
        )
        try equal(
            geometry.resolve(location: CGPoint(x: folderMidX, y: row0MidY), nodes: nodes, dragged: .app(appID: "f", sourceFolder: folderID)),
            .none
        )
        try equal(
            geometry.resolve(location: CGPoint(x: col1MidX, y: row0MidY), nodes: nodes, dragged: .app(appID: "b", sourceFolder: nil)),
            .none,
            "dropping an app on itself is ignored"
        )

        // Dragging a folder over an app reorders instead of creating a folder.
        try equal(
            geometry.resolve(location: CGPoint(x: col1MidX, y: row0MidY), nodes: nodes, dragged: .folder(folderID: folderID)),
            .insert(flatIndex: 1)
        )
        // Dropping below the last row appends.
        try equal(
            geometry.resolve(location: CGPoint(x: col1MidX, y: 300), nodes: nodes, dragged: .app(appID: "e", sourceFolder: nil)),
            .insert(flatIndex: nodes.count)
        )
    }),

    ("library.topPinnedAppsReorderPersistAndNormalize", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c", "hidden"] { library.apps[id] = makeApp(id) }
        library.hidden = ["hidden"]
        library.pages = [[.app("a"), .app("b"), .app("c")]]

        try check(LibraryOps.pinTopApp("a", in: &library), "pin a")
        try check(!LibraryOps.pinTopApp("a", in: &library), "duplicate top pin ignored")
        try check(LibraryOps.pinTopApp("b", in: &library), "pin b")
        try check(!LibraryOps.pinTopApp("hidden", in: &library), "hidden app rejected from top pins")
        try check(!LibraryOps.pinTopApp("missing", in: &library), "missing app rejected from top pins")
        try equal(library.pinnedTopApps, ["a", "b"])

        try check(LibraryOps.insertTopApp("c", at: 0, in: &library), "insert c at front")
        try equal(library.pinnedTopApps, ["c", "a", "b"])
        try check(LibraryOps.insertTopApp("b", at: 0, in: &library), "move already-pinned b to front")
        try equal(library.pinnedTopApps, ["b", "c", "a"])
        try check(LibraryOps.insertTopApp("c", at: 99, in: &library), "out-of-range insertion appends")
        try equal(library.pinnedTopApps, ["b", "a", "c"])
        try check(LibraryOps.moveTopApp(from: 2, to: 0, in: &library), "move top pin to front slot")
        try equal(library.pinnedTopApps, ["c", "b", "a"])
        try check(!LibraryOps.moveTopApp(from: 1, to: 1, in: &library), "self move rejected")
        try check(!LibraryOps.moveTopApp(from: 0, to: 9, in: &library), "out-of-range move rejected")
        try check(LibraryOps.unpinTopApp("b", in: &library), "unpin b")
        try equal(library.pinnedTopApps, ["c", "a"])
        try check(!LibraryOps.unpinTopApp("b", in: &library), "unpinning absent app is a no-op")

        // normalize removes duplicates/missing/hidden entries while preserving order.
        library.pinnedTopApps = ["a", "missing", "c", "a", "hidden"]
        LibraryOps.normalize(&library)
        try equal(library.pinnedTopApps, ["a", "c"])
        LibraryOps.removeApp("c", from: &library)
        try equal(library.pinnedTopApps, ["a"], "removing an app clears its top pin")

        library.pinnedTopApps = ["a", "b"]
        let encoded = try JSONEncoder().encode(library)
        let decoded = try JSONDecoder().decode(AppLibrary.self, from: encoded)
        try equal(decoded.pinnedTopApps, ["a", "b"], "top pins persist in library JSON")
        let legacy = "{\"apps\":{},\"folders\":{},\"pages\":[[]],\"hidden\":[]}"
        let legacyDecoded = try JSONDecoder().decode(AppLibrary.self, from: Data(legacy.utf8))
        try equal(legacyDecoded.pinnedTopApps, [], "legacy config defaults to no top pins")
    }),

    ("library.normalizeDropsDuplicatesEmptyFoldersAndAppendsOrphans", {
        var library = AppLibrary.empty
        for id in ["a", "b", "c", "orphan", "hidden"] { library.apps[id] = makeApp(id) }
        library.hidden = ["hidden"]
        let emptyFolder = UUID()
        library.folders[emptyFolder] = AppFolder(id: emptyFolder, name: "空", appIDs: [])
        let validFolder = UUID()
        library.folders[validFolder] = AppFolder(id: validFolder, name: "组", appIDs: ["b", "b", "ghost"])
        library.pages = [[.app("a"), .app("a"), .folder(emptyFolder), .folder(validFolder), .folder(UUID())], []]
        LibraryOps.normalize(&library)
        try equal(library.pages.count, 1)
        try equal(library.folders.count, 1)
        try equal(library.folders[validFolder]?.appIDs, ["b"], "duplicate/unknown folder members removed")
        // a, folder, hidden excluded, c and orphan appended in sorted order
        try check(library.pages[0].contains(.app("a")), "a kept")
        try check(library.pages[0].contains(.folder(validFolder)), "valid folder kept")
        try check(!library.pages[0].contains(.app("hidden")), "hidden app excluded from pages")
        try check(library.pages[0].contains(.app("c")) && library.pages[0].contains(.app("orphan")), "orphan apps appended")
        try check(library.apps["hidden"] != nil, "hidden app still in library")
    }),

    ("library.removeFolderEverywhereCleansDockPins", {
        var config = ConfigDocument()
        config.library.apps["a"] = makeApp("a")
        config.library.apps["b"] = makeApp("b")
        let folderID = UUID()
        config.library.folders[folderID] = AppFolder(id: folderID, name: "F", appIDs: ["a", "b"])
        config.library.pages = [[.folder(folderID)]]
        let dock = DockConfig(id: UUID(), edge: .left, pinned: [.launcher, .folder(folderID)])
        config.displays["d"] = DisplayProfile(displayUUID: "d", docks: [dock])
        LibraryOps.removeFolderEverywhere(folderID, from: &config)
        try equal(config.displays["d"]?.docks.first?.pinned, [.launcher])
        try check(config.library.folders[folderID] == nil, "folder deleted")
        try equal(config.library.pages, [[.app("a"), .app("b")]], "folder apps returned to page")
    }),

    // MARK: Search

    ("search.ranksPrefixAndFindsCJKAndBundleID", {
        var library = AppLibrary.empty
        library.apps["com.apple.Safari"] = AppItem(bundleID: "com.apple.Safari", name: "Safari", path: "/Safari.app")
        library.apps["com.example.SafariTech"] = AppItem(bundleID: "com.example.SafariTech", name: "SafariTech", path: "/ST.app")
        library.apps["com.apple.Notes"] = AppItem(bundleID: "com.apple.Notes", name: "备忘录", path: "/Notes.app")
        library.apps["com.hidden"] = AppItem(bundleID: "com.hidden", name: "Safari Hidden", path: "/H.app")
        library.hidden = ["com.hidden"]
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "苹果", appIDs: ["com.apple.Notes"])
        library.pages = [[.app("com.apple.Safari"), .app("com.example.SafariTech"), .folder(folderID)]]

        let safari = LibrarySearch.search(library: library, query: "safari")
        try equal(safari.map(\.appID), ["com.apple.Safari", "com.example.SafariTech"], "exact before prefix; hidden excluded")
        let cjk = LibrarySearch.search(library: library, query: "备忘录")
        try equal(cjk.first?.appID, "com.apple.Notes")
        try equal(cjk.first?.folderName, "苹果", "search result carries folder info")
        try equal(LibrarySearch.search(library: library, query: "  "), [], "blank query returns nothing")
        let byID = LibrarySearch.search(library: library, query: "example.safaritech")
        try equal(byID.first?.appID, "com.example.SafariTech")
        try check(LibrarySearch.search(library: library, query: "notes").first?.appID == "com.apple.Notes", "bundle id match for Notes")
    }),

    ("search.includesTrashByNameAndCrossLanguageAliases", {
        var library = AppLibrary.empty
        library.apps["com.apple.Safari"] = AppItem(bundleID: "com.apple.Safari", name: "Safari", path: "/Safari.app")
        library.apps["com.example.TrashCan"] = AppItem(bundleID: "com.example.TrashCan", name: "TrashCan", path: "/T.app")

        let exactChinese = LibrarySearch.searchEntries(library: library, query: "废纸篓", trashName: "废纸篓")
        try equal(exactChinese.first, .trash(name: "废纸篓"), "exact localized name ranks first")
        try equal(exactChinese.first?.id, "trash", "trash entry has a stable id")
        let prefixChinese = LibrarySearch.searchEntries(library: library, query: "废纸", trashName: "废纸篓")
        try equal(prefixChinese.first, .trash(name: "废纸篓"), "localized prefix finds Trash")
        let englishAliasInChineseUI = LibrarySearch.searchEntries(library: library, query: "trash", trashName: "废纸篓")
        try equal(englishAliasInChineseUI.first, .trash(name: "废纸篓"), "English alias works under Chinese UI")
        let chineseAliasInEnglishUI = LibrarySearch.searchEntries(library: library, query: "废纸篓", trashName: "Trash")
        try equal(chineseAliasInEnglishUI.first, .trash(name: "Trash"), "Chinese alias works under English UI")
        let exactEnglish = LibrarySearch.searchEntries(library: library, query: "trash", trashName: "Trash")
        try equal(exactEnglish.first, .trash(name: "Trash"), "exact English name ranks ahead of an app containing trash")
        try check(exactEnglish.contains(.app(LibrarySearchResult(appID: "com.example.TrashCan", name: "TrashCan"))), "matching apps still appear alongside Trash")
        let unrelated = LibrarySearch.searchEntries(library: library, query: "safari", trashName: "废纸篓")
        try equal(unrelated.map(\.id), ["app:com.apple.Safari"], "unrelated queries do not show Trash")
        try equal(LibrarySearch.searchEntries(library: library, query: "  ", trashName: "废纸篓"), [], "blank query returns nothing")
        try equal(LibrarySearch.searchEntries(library: library, query: "saf", trashName: "废纸篓", limit: 1).count, 1, "limit applies to combined entries")
        try equal(LibrarySearch.searchEntries(library: library, query: "trash", trashName: "废纸篓", limit: 1).map(\.id), ["trash"], "trash can survive a one-result limit")
    }),

    // MARK: Geometry

    ("geometry.primaryScreenInsetsAndNativeDockMeasured", {
        let primary = ScreenGeometry(
            uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38,
            isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169)
        )
        try equal(primary.topInset, 40, "topInset uses max(menu bar gap, safe area)")
        let footprint = try NativeDockCalculator.footprint(for: primary, prefs: .defaults)
        try equal(footprint?.edge, .bottom)
        try equal(footprint?.thickness, 67)
        try equal(footprint?.estimated, false)
        try equal(footprint?.measuredVisible, true)

        let leftPrefs = NativeDockPrefs(autohide: false, orientation: .left, tilesize: 48, magnification: false, largesize: 80)
        let leftScreen = ScreenGeometry(
            uuid: "x", name: "X", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 84, y: 0, width: 1716, height: 1129), safeAreaTop: 0,
            isBuiltin: false, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169)
        )
        let leftFootprint = try NativeDockCalculator.footprint(for: leftScreen, prefs: leftPrefs)
        try equal(leftFootprint?.edge, .left)
        try equal(leftFootprint?.thickness, 84)
    }),

    ("geometry.autohideReservesEstimateOnlyWhileRevealedOnPrimary", {
        let prefs = NativeDockPrefs(autohide: true, orientation: .bottom, tilesize: 47, magnification: false, largesize: 80)
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        try check(NativeDockCalculator.footprint(for: primary, prefs: prefs) == nil, "hidden auto-hide Dock reserves no band")
        let fp = try NativeDockCalculator.footprint(for: primary, prefs: prefs, autohideRevealed: true)
        try equal(fp?.thickness, 67, "47 + 20 estimate once revealed")
        try equal(fp?.estimated, true)
        try equal(fp?.measuredVisible, false)
        let magPrefs = NativeDockPrefs(autohide: true, orientation: .bottom, tilesize: 47, magnification: true, largesize: 87)
        let magFP = try NativeDockCalculator.footprint(for: primary, prefs: magPrefs, autohideRevealed: true)
        try equal(magFP?.thickness, 87, "magnification adds half of (largesize - tilesize)")

        let external = ScreenGeometry(uuid: "e", name: "E", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        try check(NativeDockCalculator.footprint(for: external, prefs: prefs, autohideRevealed: true) == nil, "non-primary screen reserves nothing for auto-hidden Dock")
        try check(NativeDockCalculator.normalizedOrientation("bogus") == .bottom, "unknown orientation falls back to bottom")
    }),

    ("geometry.nativeDockAutoHideRevealZonesFollowOrientationAndDisplay", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let external = ScreenGeometry(uuid: "e", name: "E", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        let bottom = NativeDockPrefs(autohide: true, orientation: .bottom, tilesize: 47, magnification: false, largesize: 80)
        try check(NativeDockReveal.shouldReveal(pointer: CGPoint(x: 900, y: 1), screen: primary, prefs: bottom), "bottom edge reveals")
        try check(!NativeDockReveal.shouldReveal(pointer: CGPoint(x: 900, y: 20), screen: primary, prefs: bottom), "pointer inside band does not begin reveal")
        try check(NativeDockReveal.shouldHold(pointer: CGPoint(x: 900, y: 20), screen: primary, prefs: bottom), "pointer inside revealed band holds it")
        try check(NativeDockReveal.shouldHold(pointer: CGPoint(x: 900, y: 1), screen: primary, prefs: bottom), "edge holds it")
        try check(!NativeDockReveal.shouldHold(pointer: CGPoint(x: 900, y: 100), screen: primary, prefs: bottom), "leaving the band lets it hide")
        try check(!NativeDockReveal.shouldReveal(pointer: CGPoint(x: -10, y: 1), screen: external, prefs: bottom), "non-primary screen has no auto-hide zone")

        let left = NativeDockPrefs(autohide: true, orientation: .left, tilesize: 47, magnification: false, largesize: 80)
        try check(NativeDockReveal.shouldReveal(pointer: CGPoint(x: 1, y: 500), screen: primary, prefs: left), "left edge reveals a left Dock")
        try check(NativeDockReveal.shouldHold(pointer: CGPoint(x: 40, y: 500), screen: primary, prefs: left), "left revealed band holds it")
        try check(!NativeDockReveal.shouldHold(pointer: CGPoint(x: 100, y: 500), screen: primary, prefs: left), "away from a left Dock releases it")

        let off = NativeDockPrefs(autohide: false, orientation: .bottom, tilesize: 47, magnification: false, largesize: 80)
        try check(!NativeDockReveal.shouldReveal(pointer: CGPoint(x: 900, y: 1), screen: primary, prefs: off), "non-auto-hide Dock has no reveal state")
    }),

    ("geometry.nativeDockRevealPolicyWaitsForRealObservation", {
        // Pointer at the edge while the real Dock is still hidden must not move LaunchDock up.
        try equal(NativeDockRevealPolicy.resolve(observed: false, currentRevealed: false, atEdge: true, pointerInBand: true), false)
        try equal(NativeDockRevealPolicy.resolve(observed: false, currentRevealed: false, atEdge: true, pointerInBand: false), false)
        // The real Dock appearing is what starts the reservation.
        try equal(NativeDockRevealPolicy.resolve(observed: true, currentRevealed: false, atEdge: true, pointerInBand: false), true)
        // The real Dock hiding releases it immediately.
        try equal(NativeDockRevealPolicy.resolve(observed: false, currentRevealed: true, atEdge: false, pointerInBand: false), false)
        // No observation available: never reveal from pointer contact alone.
        try equal(NativeDockRevealPolicy.resolve(observed: nil, currentRevealed: false, atEdge: true, pointerInBand: true), false)
        // Already confirmed revealed + observation lost: hold inside the band, release after leaving.
        try equal(NativeDockRevealPolicy.resolve(observed: nil, currentRevealed: true, atEdge: false, pointerInBand: true), true)
        try equal(NativeDockRevealPolicy.resolve(observed: nil, currentRevealed: true, atEdge: false, pointerInBand: false), nil)
    }),

    ("geometry.nativeDockWindowProbeUsesRealOnscreenState", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let dockPID: Int32 = 418
        let rect = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let hidden = WindowSnapshot(ownerPID: dockPID, ownerName: "Dock", layer: 20, bounds: rect, isOnscreen: false)
        let shown = WindowSnapshot(ownerPID: dockPID, ownerName: "Dock", layer: 20, bounds: rect, isOnscreen: true)
        try equal(NativeDockWindowProbe.revealed(windows: [hidden], dockPID: dockPID, screen: primary), false, "hidden auto-hide Dock window is off-screen")
        try equal(NativeDockWindowProbe.revealed(windows: [shown], dockPID: dockPID, screen: primary), true, "revealed Dock window is on-screen")
        try equal(NativeDockWindowProbe.revealed(windows: [hidden, shown], dockPID: dockPID, screen: primary), true, "any on-screen Dock bar counts")

        let wrongLayer = WindowSnapshot(ownerPID: dockPID, ownerName: "Dock", layer: 3, bounds: rect, isOnscreen: true)
        try equal(NativeDockWindowProbe.revealed(windows: [wrongLayer], dockPID: dockPID, screen: primary), nil, "non-Dock-window layer is ignored")
        let otherApp = WindowSnapshot(ownerPID: 123, ownerName: "LaunchDock", layer: 20, bounds: rect, isOnscreen: true)
        try equal(NativeDockWindowProbe.revealed(windows: [otherApp], dockPID: dockPID, screen: primary), nil, "other processes are ignored")
        let externalDock = WindowSnapshot(ownerPID: dockPID, ownerName: "Dock", layer: 20, bounds: CGRect(x: -437, y: -1440, width: 2560, height: 1440), isOnscreen: true)
        try equal(NativeDockWindowProbe.revealed(windows: [externalDock], dockPID: dockPID, screen: primary), nil, "Dock window on another display is not evidence for this screen")
        try equal(NativeDockWindowProbe.revealed(windows: [shown], dockPID: nil, screen: primary), nil, "missing Dock PID yields unknown")
    }),

    ("geometry.hiddenDockWindowWithoutOnscreenKeyReservesNoBand", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let dockPID: Int32 = 418
        let bounds: [String: Any] = [
            "X": NSNumber(value: 0),
            "Y": NSNumber(value: 0),
            "Width": NSNumber(value: 1800),
            "Height": NSNumber(value: 1169)
        ]
        var rawDockWindow: [String: Any] = [
            kCGWindowOwnerPID as String: NSNumber(value: dockPID),
            kCGWindowOwnerName as String: "Dock",
            kCGWindowLayer as String: NSNumber(value: NativeDockWindowProbe.dockWindowLayer),
            kCGWindowBounds as String: bounds
        ]

        // .optionAll omits kCGWindowIsOnscreen for off-screen windows, including the
        // auto-hidden native Dock's full-screen bar window.
        let hiddenSnapshots = WindowSnapshotParser.snapshots(fromWindowInfo: [rawDockWindow], onScreenOnly: false)
        try equal(hiddenSnapshots.count, 1)
        try equal(hiddenSnapshots[0].isOnscreen, false, "missing kCGWindowIsOnscreen in optionAll means off-screen")
        try equal(hiddenSnapshots[0].ownerPID, dockPID)
        try equal(hiddenSnapshots[0].layer, NativeDockWindowProbe.dockWindowLayer)
        try equal(hiddenSnapshots[0].bounds, CGRect(x: 0, y: 0, width: 1800, height: 1169))

        let observedHidden = NativeDockWindowProbe.revealed(windows: hiddenSnapshots, dockPID: dockPID, screen: primary)
        try equal(observedHidden, false, "hidden auto-hide Dock is observed as not revealed")
        let prefs = NativeDockPrefs(autohide: true, orientation: .bottom, tilesize: 47, magnification: false, largesize: 80)
        let hiddenFootprint = NativeDockCalculator.footprint(for: primary, prefs: prefs, autohideRevealed: observedHidden ?? true)
        try check(hiddenFootprint == nil, "hidden Dock reserves no band, so LaunchDock sits flush with the edge")
        let hiddenLayout = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: hiddenFootprint)
        try equal(hiddenLayout.edgeOffset, 0, "no extra edge offset while the auto-hidden Dock stays hidden")
        try equal(hiddenLayout.stripFrame.minY, 0, "bottom strip touches the physical screen edge")

        // Once the Dock actually reveals, the same window reports kCGWindowIsOnscreen = 1.
        rawDockWindow[kCGWindowIsOnscreen as String] = NSNumber(value: 1)
        let shownSnapshots = WindowSnapshotParser.snapshots(fromWindowInfo: [rawDockWindow], onScreenOnly: false)
        try equal(shownSnapshots[0].isOnscreen, true)
        let observedShown = NativeDockWindowProbe.revealed(windows: shownSnapshots, dockPID: dockPID, screen: primary)
        try equal(observedShown, true, "revealed Dock is observed as on-screen")
        let shownFootprint = NativeDockCalculator.footprint(for: primary, prefs: prefs, autohideRevealed: true)
        try equal(shownFootprint?.thickness, 67, "revealed Dock still reserves its estimated band")
        try equal(DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: shownFootprint).edgeOffset, 75, "revealed Dock moves LaunchDock up by 67 + 8 gap")

        // An explicit 0 is off-screen too, and .optionOnScreenOnly entries stay visible without the key.
        rawDockWindow[kCGWindowIsOnscreen as String] = NSNumber(value: 0)
        try equal(WindowSnapshotParser.snapshots(fromWindowInfo: [rawDockWindow], onScreenOnly: false)[0].isOnscreen, false, "explicit 0 means off-screen")
        rawDockWindow.removeValue(forKey: kCGWindowIsOnscreen as String)
        try equal(WindowSnapshotParser.snapshots(fromWindowInfo: [rawDockWindow], onScreenOnly: true)[0].isOnscreen, true, "optionOnScreenOnly entries without the key are visible")
    }),

    ("geometry.layoutLeftEdgeAndNativeDockOffset", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let layout = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(layout.triggerFrame, CGRect(x: 0, y: 0, width: 4, height: 1129))
        try equal(layout.stripThickness, 76)
        try equal(layout.workFrame, CGRect(x: 0, y: 67, width: 1800, height: 1062), "work area is the screen minus menu bar and Dock band")
        try equal(layout.stripFrame, CGRect(x: 0, y: 562, width: 76, height: 72), "left strip hugs its one launcher item and centers inside the work area")
        try equal(layout.panelFrame, CGRect(x: 0, y: 67, width: 580, height: 1062), "left panel stops above the bottom Dock band")
        try equal(layout.edgeOffset, 0)

        let bottomNative = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)
        let leftWithBottomNative = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 10, nativeFootprint: bottomNative)
        try equal(leftWithBottomNative.edgeOffset, 10, "bottom Dock does not offset a left Dock; margin applies")
        try equal(leftWithBottomNative.stripFrame, CGRect(x: 10, y: 562, width: 76, height: 72))
        try equal(leftWithBottomNative.panelFrame, CGRect(x: 10, y: 67, width: 580, height: 1062), "cross-edge panel never enters the bottom Dock band")
        try equal(leftWithBottomNative.workFrame, CGRect(x: 0, y: 67, width: 1800, height: 1062))

        let bottomLayout = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 12, nativeFootprint: bottomNative)
        try equal(bottomLayout.edgeOffset, 87, "67 + 8 + 12")
        try equal(bottomLayout.reservedNativeThickness, 67)
        try equal(bottomLayout.stripFrame, CGRect(x: 864, y: 87, width: 72, height: 76))
        try equal(bottomLayout.panelFrame, CGRect(x: 0, y: 87, width: 1800, height: 440))
        try equal(bottomLayout.triggerFrame, CGRect(x: 0, y: 0, width: 1800, height: 4))
    }),

    ("geometry.layoutRightTopAndExternalEdges", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let right = DockLayoutCalculator.layout(screen: primary, edge: .right, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(right.triggerFrame, CGRect(x: 1796, y: 0, width: 4, height: 1129))
        try equal(right.stripFrame, CGRect(x: 1724, y: 562, width: 76, height: 72))
        try equal(right.panelFrame, CGRect(x: 1220, y: 67, width: 580, height: 1062))

        let leftNative = NativeDockFootprint(edge: .left, thickness: 80, estimated: false, measuredVisible: true)
        let rightWithLeftNative = DockLayoutCalculator.layout(screen: primary, edge: .right, iconSize: 56, edgeMargin: 0, nativeFootprint: leftNative)
        try equal(rightWithLeftNative.edgeOffset, 0, "left native Dock does not offset right LaunchDock")
        try equal(rightWithLeftNative.workFrame, CGRect(x: 80, y: 67, width: 1720, height: 1062), "work area excludes the left native Dock band too")
        try equal(rightWithLeftNative.panelFrame.maxX, 1800, "right panel still ends at the right edge")

        let leftWithLeftNative = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 56, edgeMargin: 5, nativeFootprint: leftNative)
        try equal(leftWithLeftNative.edgeOffset, 93)
        try equal(leftWithLeftNative.stripThickness, 84)
        try equal(leftWithLeftNative.stripFrame.origin.x, 93)
        try equal(leftWithLeftNative.panelFrame.origin.x, 93)
        try equal(leftWithLeftNative.panelFrame.minY, 67)

        let top = DockLayoutCalculator.layout(screen: primary, edge: .top, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(top.triggerFrame, CGRect(x: 0, y: 1165, width: 1800, height: 4))
        try equal(top.stripFrame, CGRect(x: 864, y: 1053, width: 72, height: 76), "top dock sits below menu bar")
        try equal(top.panelFrame, CGRect(x: 0, y: 689, width: 1800, height: 440))

        let external = ScreenGeometry(uuid: "e", name: "E", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        let extLeft = DockLayoutCalculator.layout(screen: external, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(extLeft.triggerFrame, CGRect(x: -437, y: 1169, width: 4, height: 1440), "external topInset 0 means full height")
        try equal(extLeft.stripFrame, CGRect(x: -437, y: 1853, width: 76, height: 72))
        try equal(extLeft.panelFrame, CGRect(x: -437, y: 1169, width: 580, height: 1440))
    }),

    ("geometry.fullscreenSpaceIgnoresHiddenNativeDockBand", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let bottomNative = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)

        // Fullscreen Space: Dock hidden -> left panel uses the full height below the menu-bar inset.
        let left = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative, nativeDockHidden: true)
        try equal(left.workFrame, CGRect(x: 0, y: 0, width: 1800, height: 1129), "fullscreen work area expands to the bottom edge")
        try equal(left.stripFrame, CGRect(x: 0, y: 528.5, width: 76, height: 72))
        try equal(left.panelFrame, CGRect(x: 0, y: 0, width: 580, height: 1129))
        try equal(left.edgeOffset, 0)
        try equal(left.reservedNativeThickness, 0)

        // Same-edge bottom LaunchDock in fullscreen: no Dock + gap offset; only the user's margin remains.
        let bottom = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 12, nativeFootprint: bottomNative, nativeDockHidden: true)
        try equal(bottom.edgeOffset, 12, "fullscreen ignores native Dock offset")
        try equal(bottom.reservedNativeThickness, 0)
        try equal(bottom.stripFrame, CGRect(x: 864, y: 12, width: 72, height: 76))
        try equal(bottom.panelFrame, CGRect(x: 0, y: 12, width: 1800, height: 440))
    }),

    ("geometry.deepHideIgnoresStaleDockInsetButKeepsOwnBandPolicy", {
        try check(!NativeDockBandPolicy.ignoresNativeDockBand(fullscreen: false, deepHide: false), "a visible desktop Dock band is respected")
        try check(NativeDockBandPolicy.ignoresNativeDockBand(fullscreen: false, deepHide: true), "deep hide ignores the Dock band")
        try check(NativeDockBandPolicy.ignoresNativeDockBand(fullscreen: true, deepHide: false), "fullscreen ignores the Dock band")
        try check(NativeDockBandPolicy.reservesOwnBand(fullscreen: false, autoHide: false), "desktop dock reserves its own band")
        try check(!NativeDockBandPolicy.reservesOwnBand(fullscreen: false, autoHide: true), "auto-hide dock does not reserve a band")
        try check(!NativeDockBandPolicy.reservesOwnBand(fullscreen: true, autoHide: false), "fullscreen hides LaunchDock's own band")

        // visibleFrame can still report the pre-deep-hide Dock inset; the dock must stay flush anyway
        // while the menu-bar inset remains respected.
        let staleBottom = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let bottomNative = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)
        let deepHide = NativeDockBandPolicy.ignoresNativeDockBand(fullscreen: false, deepHide: true)
        let bottom = DockLayoutCalculator.layout(screen: staleBottom, edge: .bottom, iconSize: 48, edgeMargin: 12, nativeFootprint: bottomNative, nativeDockHidden: deepHide)
        try equal(bottom.workFrame, CGRect(x: 0, y: 0, width: 1800, height: 1129), "stale Dock inset is ignored while the menu-bar inset stays")
        try equal(bottom.edgeOffset, 12, "only the user margin remains")
        try equal(bottom.stripFrame.minY, 12)
        try equal(bottom.reservedNativeThickness, 0)

        let staleLeft = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 80, y: 0, width: 1720, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let left = DockLayoutCalculator.layout(screen: staleLeft, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, nativeDockHidden: deepHide)
        try equal(left.workFrame, CGRect(x: 0, y: 0, width: 1800, height: 1129))
        try equal(left.stripFrame.minX, 0)

        let top = DockLayoutCalculator.layout(screen: staleBottom, edge: .top, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative, nativeDockHidden: deepHide)
        try equal(top.stripFrame.maxY, 1129, "top dock still stays below the menu bar")
    }),

    ("geometry.crossEdgeLaunchDockAvoidsNativeDockBandOnThatEdge", {
        // Native Dock on the left (visibleFrame already reserves 80pt), LaunchDock on bottom/right.
        let leftDockScreen = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 80, y: 0, width: 1720, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let leftNative = NativeDockFootprint(edge: .left, thickness: 80, estimated: false, measuredVisible: true)
        let bottom = DockLayoutCalculator.layout(screen: leftDockScreen, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: leftNative)
        try equal(bottom.workFrame, CGRect(x: 80, y: 0, width: 1720, height: 1129))
        try equal(bottom.stripFrame, CGRect(x: 904, y: 0, width: 72, height: 76), "bottom strip centered in the area right of the native Dock")
        try equal(bottom.panelFrame, CGRect(x: 80, y: 0, width: 1720, height: 440), "bottom panel never enters the left Dock band")
        try equal(bottom.edgeOffset, 0)

        let right = DockLayoutCalculator.layout(screen: leftDockScreen, edge: .right, iconSize: 48, edgeMargin: 0, nativeFootprint: leftNative)
        try equal(right.stripFrame, CGRect(x: 1724, y: 528.5, width: 76, height: 72))
        try equal(right.panelFrame, CGRect(x: 1220, y: 0, width: 580, height: 1129))
        try equal(right.workFrame, CGRect(x: 80, y: 0, width: 1720, height: 1129))

        // Top LaunchDock with a bottom native Dock: panel stays below the menu bar and has room above the Dock.
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let bottomNative = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)
        let top = DockLayoutCalculator.layout(screen: primary, edge: .top, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative)
        try equal(top.stripFrame, CGRect(x: 864, y: 1053, width: 72, height: 76))
        try equal(top.panelFrame, CGRect(x: 0, y: 689, width: 1800, height: 440))
        try check(top.panelFrame.minY >= 67, "top panel above bottom native Dock")
    }),

    ("geometry.nativeDockGrowthMovesLaunchDockAway", {
        // Simulates dragging the native Dock separator: the Dock band grows from 67pt to 100pt.
        let screen67 = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let screen100 = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 100, width: 1800, height: 1029), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let fp67 = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)
        let fp100 = NativeDockFootprint(edge: .bottom, thickness: 100, estimated: false, measuredVisible: true)

        // Same-edge bottom LaunchDock: strip and panel move up by the exact delta (33pt).
        let bottomBefore = DockLayoutCalculator.layout(screen: screen67, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: fp67)
        let bottomAfter = DockLayoutCalculator.layout(screen: screen100, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: fp100)
        try equal(bottomBefore.stripFrame.minY, 75)
        try equal(bottomAfter.stripFrame.minY, 108)
        try equal(bottomAfter.stripFrame.minY - bottomBefore.stripFrame.minY, 33, "bottom strip moves away as the native Dock grows")
        try equal(bottomAfter.panelFrame.minY - bottomBefore.panelFrame.minY, 33, "bottom panel moves away by the same delta")
        try equal(bottomAfter.edgeOffset - bottomBefore.edgeOffset, 33)

        // Cross-edge left LaunchDock: panel bottom follows the Dock band exactly; strip re-centers.
        let leftBefore = DockLayoutCalculator.layout(screen: screen67, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: fp67)
        let leftAfter = DockLayoutCalculator.layout(screen: screen100, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: fp100)
        try equal(leftBefore.panelFrame.minY, 67)
        try equal(leftAfter.panelFrame.minY, 100)
        try equal(leftAfter.panelFrame.maxY, leftBefore.panelFrame.maxY, "top edge stays below the menu bar")
        try equal(leftAfter.panelFrame.height, leftBefore.panelFrame.height - 33)
        try equal(leftAfter.stripFrame.midY - leftBefore.stripFrame.midY, 16.5, "centered strip shifts by half the work-area delta")
    }),

    ("geometry.autohideFootprintReservesNativeDockBandAcrossEdges", {
        // Native Dock auto-hidden: visibleFrame has no Dock inset, so the estimated footprint must carve it out.
        let screen = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let estimated67 = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: true, measuredVisible: false)
        let estimated87 = NativeDockFootprint(edge: .bottom, thickness: 87, estimated: true, measuredVisible: false)

        let left = DockLayoutCalculator.layout(screen: screen, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: estimated67)
        try equal(left.workFrame, CGRect(x: 0, y: 67, width: 1800, height: 1062), "estimated Dock band excluded even when visibleFrame doesn't include it")
        try equal(left.panelFrame, CGRect(x: 0, y: 67, width: 580, height: 1062), "cross-edge panel reserves the estimated Dock band")
        try equal(left.stripFrame, CGRect(x: 0, y: 562, width: 76, height: 72))
        try equal(left.edgeOffset, 0)

        let bottom = DockLayoutCalculator.layout(screen: screen, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: estimated67)
        try equal(bottom.stripFrame.minY, 75, "67 estimated + 8 gap")
        try equal(bottom.panelFrame.minY, 75)
        try equal(bottom.edgeOffset, 75)
        try equal(bottom.reservedNativeThickness, 67)

        let magnified = DockLayoutCalculator.layout(screen: screen, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: estimated87)
        try equal(magnified.stripFrame.minY, 95, "larger magnification estimate moves the strip further away")
        try equal(magnified.stripFrame.minY - bottom.stripFrame.minY, 20)

        // While the native Dock's auto-hide is hidden (footprint nil), LaunchDock reclaims the full edge.
        let hiddenLeft = DockLayoutCalculator.layout(screen: screen, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(hiddenLeft.workFrame, CGRect(x: 0, y: 0, width: 1800, height: 1129), "hidden auto-hide Dock leaves the full work area")
        try equal(hiddenLeft.panelFrame, CGRect(x: 0, y: 0, width: 580, height: 1129))
        try equal(hiddenLeft.stripFrame, CGRect(x: 0, y: 528.5, width: 76, height: 72))
        let hiddenBottom = DockLayoutCalculator.layout(screen: screen, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(hiddenBottom.stripFrame.minY, 0, "bottom strip sits flush with the edge when the native Dock is hidden")
        try equal(hiddenBottom.panelFrame.minY, 0)
        try equal(hiddenBottom.edgeOffset, 0)

        let huge = NativeDockFootprint(edge: .bottom, thickness: 5000, estimated: true, measuredVisible: false)
        let fallback = DockLayoutCalculator.layout(screen: screen, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: huge)
        try equal(fallback.workFrame, screen.visibleFrame, "degenerate footprint falls back to visibleFrame instead of collapsing")
    }),

    ("geometry.stripLengthTracksPinnedContent", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let folderID = UUID()

        // One launcher: short pill that hugs its icon instead of a fixed 460pt track.
        let one = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil)
        try equal(one.stripFrame, CGRect(x: 0, y: 562, width: 76, height: 72), "single item hugs its icon")

        // Nine items reproduce the reported overflow: 9*48 + 8*10 + 24 = 536pt.
        let ninePins: [PinnedItem] = [.launcher] + (0..<8).map { .app("app.\($0)") }
        let nine = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: ninePins)
        try equal(nine.stripFrame, CGRect(x: 0, y: 330, width: 76, height: 536), "nine items grow the strip to 536pt and stay centered")
        try equal(DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: ninePins).length, 536)
        try check(nine.stripFrame.minY >= nine.workFrame.minY && nine.stripFrame.maxY <= nine.workFrame.maxY, "grown strip stays inside the work area")

        // Separator and folder contribute their real along-axis sizes: 48 + 5 + 48 + 48 + 3*10 + 24 = 203pt.
        let mixed: [PinnedItem] = [.launcher, .separator, .folder(folderID), .app("app.0")]
        let mixedLayout = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: mixed)
        try equal(mixedLayout.stripFrame.height, 214, "separator (16pt grab area) and folder participate in strip length")

        // Spacing changes the length between items: 4 icons, spacing 0 -> 216pt; spacing 20 -> 276pt.
        let fourPins: [PinnedItem] = (0..<4).map { .app("app.\($0)") }
        let tight = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: fourPins, spacing: 0)
        let loose = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: fourPins, spacing: 20)
        try equal(tight.stripFrame.height, 216)
        try equal(loose.stripFrame.height, 276)

        // Horizontal dock grows along width: 5 apps -> 5*48 + 4*10 + 24 = 304pt, centered at x=748.
        let fivePins: [PinnedItem] = (0..<5).map { .app("app.\($0)") }
        let bottom = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: fivePins)
        try equal(bottom.stripFrame, CGRect(x: 748, y: 67, width: 304, height: 76), "bottom strip width follows pin count")
    }),

    ("geometry.stripLengthClampsToWorkAreaAndOverflowsSafely", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let thirty: [PinnedItem] = (0..<30).map { .app("app.\($0)") }
        try equal(DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: thirty).length, 1754, "30 items naturally need 1754pt")

        let left = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: thirty)
        try equal(left.stripFrame.height, 982, "clamped to work height minus 40pt margin at each end")
        try equal(left.stripFrame.minY, 107)
        try equal(left.stripFrame.maxY, 1089)
        try equal(left.stripFrame.minY - left.workFrame.minY, 40, "lower end keeps breathing room")
        try equal(left.workFrame.maxY - left.stripFrame.maxY, 40, "upper end keeps breathing room")

        // Same clamp on a horizontal dock: 60 apps -> capped at 1800 - 80 = 1720pt, centered at x=40.
        let sixty: [PinnedItem] = (0..<60).map { .app("app.\($0)") }
        let bottom = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: sixty)
        try equal(bottom.stripFrame.minX, 40)
        try equal(bottom.stripFrame.width, 1720)
        try equal(bottom.workFrame.maxX - bottom.stripFrame.maxX, 40)

        // Fullscreen work area expands; the cap follows the live work area.
        let full = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, nativeDockHidden: true, pinned: thirty)
        try equal(full.workFrame.height, 1129)
        try equal(full.stripFrame.height, 1049, "fullscreen allows 80pt more before clamping")
        try equal(full.stripFrame.minY, 40)

        // Twenty items (1174pt natural) already exceed the old fixed 460pt cap but fit comfortably here.
        let twenty: [PinnedItem] = (0..<20).map { .app("app.\($0)") }
        try equal(DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: twenty).length, 1174)
        let grown = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: twenty)
        try equal(grown.stripFrame.height, 982, "clamped only once content exceeds available work area")
    }),

    ("geometry.stripMetricsAccountForLabelsAndFolders", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let folderID = UUID()

        // Vertical labels: app tile is 48 + 6 gap + 15 text = 69pt tall; widest label is 88pt -> 88 + 24 + 4 = 116pt thick.
        let appMetrics = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: true, pinned: [.app("a")])
        try equal(appMetrics.length, 93, "48 + 6 + 15 + 24")
        try equal(appMetrics.thickness, 116, "88pt label + 24 padding + 4 breathing")
        let appLayout = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: [.app("a")], showLabels: true)
        try equal(appLayout.stripFrame, CGRect(x: 0, y: 551.5, width: 116, height: 93))

        // Folder label is 10pt text (13pt line) with a 4pt gap: 48 + 4 + 13 + 24 = 89pt; width 48+18+24+4 = 94.
        let folderMetrics = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: true, pinned: [.folder(folderID)])
        try equal(folderMetrics.length, 89)
        try equal(folderMetrics.thickness, 94)

        // Horizontal labels sit under icons: app tile is 88pt wide, 48 + 6 + 15 + 28 = 97pt tall; length adds 24.
        let bottomMetrics = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: true, pinned: [.app("a")])
        try equal(bottomMetrics.length, 112, "88pt wide tile + 24 padding")
        try equal(bottomMetrics.thickness, 97, "48 + 6 + 15 + 24 padding + 4 breathing")
        let bottomLayout = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: nil, pinned: [.app("a")], showLabels: true)
        try equal(bottomLayout.stripFrame, CGRect(x: 844, y: 67, width: 112, height: 97))

        // A lone separator at the smallest icon size still keeps the 64pt floor without collapsing.
        let sepMetrics = DockStripCalculator.metrics(edge: .left, iconSize: 28, spacing: 10, showLabels: false, pinned: [.separator])
        try equal(sepMetrics.thickness, 64, "separator cross length 32 + 28 padding/breathing stays within 64pt floor")
        try equal(sepMetrics.length, 64, "empty/small dock never collapses below 64pt")
    }),

    ("geometry.customStripHeightAndPanelSizeApplyPerDock", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let tall = DockConfig(edge: .left, appearance: DockAppearance(iconSize: 48, stripHeight: 112, panelWidth: 680))
        let tallLayout = DockLayoutCalculator.layout(screen: primary, dock: tall, nativeFootprint: nil)
        try equal(tallLayout.stripThickness, 112, "custom strip height drives the collapsed strip thickness")
        try equal(tallLayout.stripFrame.width, 112, "left/right strip height is its width")
        try equal(tallLayout.stripFrame.height, 72, "strip length still hugs pinned content")
        try equal(tallLayout.panelFrame, CGRect(x: 0, y: 67, width: 680, height: 1062), "custom panel width applies on vertical edges")
        let band = SpaceReservationBuilder.band(edge: .left, layout: tallLayout)
        try equal(band.boundary, 112, "reserved edge band follows a taller strip")

        let bottomDock = DockConfig(edge: .bottom, appearance: DockAppearance(iconSize: 48, stripHeight: 112, panelHeight: 520))
        let bottomLayout = DockLayoutCalculator.layout(screen: primary, dock: bottomDock, nativeFootprint: nil)
        try equal(bottomLayout.stripFrame, CGRect(x: 864, y: 67, width: 72, height: 112), "bottom/top strip height is its height")
        try equal(bottomLayout.panelFrame, CGRect(x: 0, y: 67, width: 1800, height: 520), "custom panel height applies on horizontal edges")

        // Content still wins over a request that is too short for the icons or labels.
        let cramped = DockConfig(edge: .left, appearance: DockAppearance(iconSize: 72, stripHeight: 64))
        try equal(DockStripCalculator.metrics(for: cramped).thickness, 100, "icon size 72 + 28 padding grows a too-short strip")
        let labeled = DockConfig(edge: .left, pinned: [.app("a")], appearance: DockAppearance(iconSize: 48, showLabels: true, stripHeight: 64))
        try equal(DockStripCalculator.metrics(for: labeled).thickness, 116, "label width keeps its required strip thickness")

        // Explicit panel sizes are honored (no hard 55% cap) but clamped to the usable work area.
        let wideOpen = DockConfig(edge: .bottom, appearance: DockAppearance(panelHeight: 900))
        let bottomOpen = DockLayoutCalculator.layout(screen: primary, dock: wideOpen, nativeFootprint: nil)
        try equal(bottomOpen.panelFrame.height, 900, "explicit panel height above the old 440/55% cap applies when it fits")
        let narrowScreen = ScreenGeometry(uuid: "n", name: "N", frame: CGRect(x: 0, y: 0, width: 500, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 500, height: 800), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: 0, y: 0, width: 500, height: 800))
        let hugePanel = DockConfig(edge: .left, appearance: DockAppearance(panelWidth: 900))
        let narrowLayout = DockLayoutCalculator.layout(screen: narrowScreen, dock: hugePanel, nativeFootprint: nil)
        try equal(narrowLayout.panelFrame.width, 480, "panel width never exceeds work width minus the 20pt margin")
    }),

    ("geometry.mirroredMinimizedWindowsExtendStripOnEveryEdge", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let base = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher])
        try equal(base.thickness, 76)
        let none = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], mirroredWindowCount: 0)
        try equal(none, base, "zero mirrored windows leaves metrics unchanged")

        // Labels OFF: mirrored windows are icon-only, exactly like pinned app tiles, so the
        // strip grows along its axis but keeps the same thickness (no window band growth).
        // Vertical: launcher 48 + divider 16 + icon-only mirror 48 + 2 gaps 20 + padding 24 = 156pt.
        let one = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], mirroredWindowCount: 1)
        try equal(one.length, 156, "icon-only mirrored window adds a divider and an icon tile along a vertical strip")
        try equal(one.thickness, 76, "labels off: mirroring a minimized window does not change strip thickness")

        // Two windows: 4 segments (launcher, divider, 2 icon tiles) -> 3 gaps = 30; 48+16+48+48+30+24 = 214.
        let two = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], mirroredWindowCount: 2)
        try equal(two.length, 214)
        try equal(two.thickness, 76, "labels off: any number of mirrored windows keeps thickness constant")

        // No divider without pinned items: 48 + 24 = 72pt.
        let mirrorsOnly = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [], mirroredWindowCount: 1)
        try equal(mirrorsOnly.length, 72, "no divider when there are no pinned items")
        try equal(mirrorsOnly.thickness, 76)

        // Horizontal bottom, labels off: 48 + 16 + 48 + 2 gaps 20 + 24 = 156pt; thickness stays 76pt.
        let bottom = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], mirroredWindowCount: 1)
        try equal(bottom.length, 156)
        try equal(bottom.thickness, 76, "labels off: bottom strip height does not grow for a mirrored window")

        // The window-avoidance band is derived from the strip's outer edge: with labels off it
        // must be byte-for-byte identical before/after a window is minimized into the dock.
        let bottomDock = DockConfig(
            edge: .bottom,
            pinned: [.launcher],
            appearance: DockAppearance(iconSize: 48, spacing: 10, showLabels: false, edgeMargin: 0),
            behavior: DockBehavior(showMinimizedWindows: true)
        )
        let bandBefore = DockLayoutCalculator.layout(screen: primary, dock: bottomDock, nativeFootprint: nil, mirroredWindowCount: 0)
        let bandAfter = DockLayoutCalculator.layout(screen: primary, dock: bottomDock, nativeFootprint: nil, mirroredWindowCount: 1)
        try equal(SpaceReservationBuilder.band(edge: .bottom, layout: bandBefore), SpaceReservationBuilder.band(edge: .bottom, layout: bandAfter), "labels off: mirroring a minimized window never moves the reserved band")
        try equal(bandAfter.stripFrame.height, 76, "labels off: strip height stays 76pt when a minimized window appears")

        // Labels ON: mirrored tiles show their title (folder-like label metrics), matching pinned tiles.
        // Vertical: launcher 48 + divider 16 + titled mirror (48 + 4 + 13 = 65) + 20 + 24 = 173pt;
        // thickness: icon + 18pt label width = 66 + 24 padding + 4 breathing = 94pt.
        let oneLabeled = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: true, pinned: [.launcher], mirroredWindowCount: 1)
        try equal(oneLabeled.length, 173)
        try equal(oneLabeled.thickness, 94)
        let bottomLabeled = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: true, pinned: [.launcher], mirroredWindowCount: 1)
        try equal(bottomLabeled.length, 174)
        try equal(bottomLabeled.thickness, 93)

        // Labels ON + an existing app tile: the app tile already reserves the label row, so a
        // mirrored minimized window does not grow the thickness either.
        let labeledPins: [PinnedItem] = [.launcher, .app("a")]
        let labeledNoMirror = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: true, pinned: labeledPins, mirroredWindowCount: 0)
        let labeledWithMirror = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: true, pinned: labeledPins, mirroredWindowCount: 1)
        try equal(labeledNoMirror.thickness, 97)
        try equal(labeledWithMirror.thickness, 97, "labels on + app tile: mirrored window shares the existing label row height")
        try check(labeledWithMirror.length > labeledNoMirror.length, "mirrored window still adds its tile along the strip")

        let dock = DockConfig(
            edge: .left,
            pinned: [.launcher],
            appearance: DockAppearance(iconSize: 48, spacing: 10, showLabels: false, edgeMargin: 0),
            behavior: DockBehavior(showMinimizedWindows: true)
        )
        let layout = DockLayoutCalculator.layout(screen: primary, dock: dock, nativeFootprint: nil, mirroredWindowCount: 1)
        try equal(layout.stripFrame.height, 156, "DockCoordinator path carries mirrored windows into the strip frame")
        try equal(layout.stripFrame.width, 76, "labels off: mirrored window leaves strip thickness at 76pt")
    }),

    ("geometry.trashUsesPinnedAppFootprintAndNormalizesOnce", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))

        for edge in Edge.allCases {
            for labels in [false, true] {
                let trashMetrics = DockStripCalculator.metrics(
                    edge: edge, iconSize: 48, spacing: 10, showLabels: labels,
                    pinned: [.launcher, .trash]
                )
                let appMetrics = DockStripCalculator.metrics(
                    edge: edge, iconSize: 48, spacing: 10, showLabels: labels,
                    pinned: [.launcher, .app("com.example")]
                )
                try equal(trashMetrics, appMetrics, "trash shares the pinned app tile metrics on every edge (labels \(labels))")
            }
        }
        let labelsOff = DockStripCalculator.metrics(edge: .bottom, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher, .trash])
        try equal(labelsOff.thickness, 76, "labels off: trash does not grow strip thickness")

        let dock = DockConfig(
            edge: .bottom,
            pinned: [.launcher, .trash],
            appearance: DockAppearance(iconSize: 48, spacing: 10, showLabels: false, edgeMargin: 0)
        )
        let layout = DockLayoutCalculator.layout(screen: primary, dock: dock, nativeFootprint: nil)
        try equal(layout.stripFrame.width, 130, "dock layout reserves one icon slot for the trash tile")
        try equal(layout.stripFrame.height, 76)

        var doc = ConfigDocument()
        doc.displays["d"] = DisplayProfile(
            displayUUID: "d",
            docks: [DockConfig(edge: .left, pinned: [.launcher, .trash, .trash])]
        )
        doc = ConfigValidator.normalized(doc)
        try equal(doc.displays["d"]?.docks.first?.pinned, [.launcher, .trash], "duplicate trash pins normalize to a single entry")
        let encoded = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(ConfigDocument.self, from: encoded)
        try equal(decoded.displays["d"]?.docks.first?.pinned, [.launcher, .trash], "trash pin persists through JSON round-trip")
    }),

    ("runningDockApps.transientPolicyFiltersBackgroundPinnedAndExcluded", {
        let base = Date(timeIntervalSince1970: 1000)
        let running = [
            RunningAppSnapshot(bundleID: "com.example.pinned", name: "Pinned", launchDate: base, isRegular: true),
            RunningAppSnapshot(bundleID: "com.example.old", name: "Old Copy", launchDate: base + 30, isRegular: true),
            RunningAppSnapshot(bundleID: "com.example.old", name: "Old", launchDate: base + 10, isRegular: true),
            RunningAppSnapshot(bundleID: "com.example.new", name: "New", launchDate: base + 20, isRegular: true),
            RunningAppSnapshot(bundleID: "com.example.bg", name: "Menu Bar Helper", launchDate: base + 5, isRegular: false),
            RunningAppSnapshot(bundleID: "com.example.excluded", name: "Excluded", launchDate: base + 1, isRegular: true),
            RunningAppSnapshot(bundleID: "", name: "Invalid", launchDate: base, isRegular: true)
        ]
        let apps = RunningDockApps.transientApps(
            running: running,
            pinned: [.launcher, .app("com.example.pinned")],
            excludedBundleIDs: ["com.example.excluded"]
        )
        try equal(
            apps.map(\.bundleID),
            ["com.example.old", "com.example.new"],
            "only regular, non-pinned, non-excluded apps remain; duplicate bundle IDs collapse"
        )
        try equal(apps.first?.name, "Old", "duplicate bundle IDs keep the earliest-launched instance regardless of input order")
    }),

    ("runningDockApps.transientAppearsInEveryDockWhereNotPinned", {
        let alpha = RunningAppSnapshot(bundleID: "com.example.alpha", name: "Alpha")
        let beta = RunningAppSnapshot(bundleID: "com.example.beta", name: "Beta")
        let gamma = RunningAppSnapshot(bundleID: "com.example.gamma", name: "Gamma")
        let running = [gamma, alpha, beta]

        let left = RunningDockApps.transientApps(running: running, pinned: [.launcher, .app("com.example.alpha")])
        try equal(left.map(\.bundleID), ["com.example.beta", "com.example.gamma"], "a dock hides only its own pinned app")
        let right = RunningDockApps.transientApps(running: running, pinned: [.launcher, .app("com.example.beta")])
        try equal(right.map(\.bundleID), ["com.example.alpha", "com.example.gamma"], "the next dock still shows the app pinned on the left")
        let bare = RunningDockApps.transientApps(running: running, pinned: [.launcher])
        try equal(bare.map(\.bundleID), ["com.example.alpha", "com.example.beta", "com.example.gamma"], "undated apps sort by name")
    }),

    ("geometry.transientRunningAppsExtendStripLikePinnedApps", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))

        // A transient running app occupies exactly the same slot as a pinned app tile.
        let pinnedEquivalent = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher, .app("x")])
        try equal(pinnedEquivalent.length, 130)
        try equal(pinnedEquivalent.thickness, 76)
        let oneTransient = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], transientAppCount: 1)
        try equal(oneTransient, pinnedEquivalent, "one transient app matches one pinned app slot")
        let twoTransient = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], transientAppCount: 2)
        try equal(twoTransient.length, 188, "launcher + 2 transient apps + 2 gaps + padding")
        let zeroTransient = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher], transientAppCount: 0)
        try equal(zeroTransient, DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [.launcher]), "zero transient apps leaves metrics unchanged")

        // Labels add the same row as pinned app tiles, on vertical and horizontal edges.
        for edge in [Edge.left, .bottom] {
            let pinnedLabeled = DockStripCalculator.metrics(edge: edge, iconSize: 48, spacing: 10, showLabels: true, pinned: [.launcher, .app("x")])
            let transientLabeled = DockStripCalculator.metrics(edge: edge, iconSize: 48, spacing: 10, showLabels: true, pinned: [.launcher], transientAppCount: 1)
            try equal(transientLabeled, pinnedLabeled, "labeled transient tile shares the app label footprint on \(edge)")
        }

        // The DockConfig layout path (used by DockCoordinator) grows the strip frame for transients.
        let dock = DockConfig(
            edge: .left,
            pinned: [.launcher],
            appearance: DockAppearance(iconSize: 48, spacing: 10, showLabels: false, edgeMargin: 0)
        )
        let layout = DockLayoutCalculator.layout(screen: primary, dock: dock, nativeFootprint: nil, transientAppCount: 1)
        try equal(layout.stripFrame.width, 76)
        try equal(layout.stripFrame.height, 130, "strip frame length includes the transient app")

        // A transient app is content for the mirror divider: pinned-empty + transient + mirror
        // gets the divider (156pt), unlike pinned-empty + mirror alone (72pt).
        let transientAndMirror = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [], mirroredWindowCount: 1, transientAppCount: 1)
        try equal(transientAndMirror.length, 156, "48 + divider 16 + 48 + gaps 20 + padding 24")
        let mirrorOnly = DockStripCalculator.metrics(edge: .left, iconSize: 48, spacing: 10, showLabels: false, pinned: [], mirroredWindowCount: 1)
        try equal(mirrorOnly.length, 72, "no divider without pinned or transient apps")

        // Sequence order: pinned apps, transient apps, mirror divider, mirrored windows.
        let orderedDock = DockConfig(
            edge: .bottom,
            pinned: [.launcher, .app("a")],
            appearance: DockAppearance(iconSize: 48, spacing: 10, magnification: 1, showLabels: false),
            behavior: DockBehavior(showMinimizedWindows: true)
        )
        let cells = DockMagnification.cells(for: orderedDock, mirroredWindowCount: 1, transientAppCount: 2)
        try equal(cells.count, 6, "2 pinned + 2 transient + divider + 1 mirror")
        try equal(cells[2].scales, true, "first transient app scales")
        try equal(cells[3].scales, true, "second transient app scales")
        try equal(cells[4].scales, false, "mirror divider follows transient apps and stays fixed")
        try equal(cells[5].scales, true, "mirrored window comes after the divider")
        let transientMagLayout = DockMagnification.layout(for: orderedDock, mirroredWindowCount: 1, transientAppCount: 2, pointer: 40)
        try equal(transientMagLayout.scales.count, 6, "magnification layout covers transient apps too")
        try equal(DockMagnification.stageHeadroom(for: orderedDock, mirroredWindowCount: 1, transientAppCount: 2), 20)
    }),

    ("geometry.dockConfigOverloadMatchesPinnedContent", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let pins: [PinnedItem] = [.launcher] + (0..<8).map { .app("app.\($0)") }
        let dock = DockConfig(edge: .left, pinned: pins, appearance: DockAppearance(iconSize: 48, spacing: 10, showLabels: false, edgeMargin: 0))
        let layout = DockLayoutCalculator.layout(screen: primary, dock: dock, nativeFootprint: nil)
        try equal(layout.stripFrame, CGRect(x: 0, y: 330, width: 76, height: 536), "DockConfig path (used by DockCoordinator) carries pinned items into geometry")
        try equal(DockStripCalculator.metrics(for: dock).length, 536)
    }),
]

let stateAndFullscreenTests: [(String, () throws -> Void)] = [

    // MARK: State machine

    ("stateMachine.desktopAutoHideRevealHideHotkeyAndDismiss", {
        var machine = DockStateMachine(startsFullscreen: false, autoHide: true)
        try equal(machine.phase, .desktopHidden, "auto-hide starts hidden on desktop")
        try equal(machine.handle(.stripEntered), [], "hidden strip ignores strip hover")
        try equal(machine.handle(.edgeEntered), [.scheduleReveal(0.08)])
        try equal(machine.handle(.edgeExited), [.cancelReveal], "leaving the edge cancels a pending reveal")
        try equal(machine.handle(.edgeEntered), [.scheduleReveal(0.08)])
        try equal(machine.handle(.revealTimeout), [.cancelReveal, .showStrip])
        try equal(machine.phase, .revealed)
        try equal(machine.handle(.stripEntered), [.cancelHide])
        try equal(machine.handle(.stripExited), [.scheduleHide(0.45)])
        try equal(machine.handle(.hideTimeout(pointerInside: true)), [.cancelHide])
        try equal(machine.handle(.hideTimeout(pointerInside: false)), [.cancelHide, .hideStrip])
        try equal(machine.phase, .desktopHidden, "auto-hide returns to desktopHidden, not fullscreenHidden")
        let hotkey = machine.handle(.hotkeyPressed)
        try equal(machine.phase, .expanded)
        try equal(hotkey, [.cancelReveal, .showPanel(focusSearch: true)])
        let dismiss = machine.handle(.dismiss)
        try equal(machine.phase, .desktopHidden)
        try equal(dismiss, [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger])
    }),

    ("stateMachine.autoHideToggleAndFullscreenExitRespectRestingPhase", {
        var machine = DockStateMachine(startsFullscreen: false, autoHide: false)
        try equal(machine.phase, .desktopPinned)
        try equal(machine.setAutoHide(true), [.cancelReveal, .cancelHide, .hideStrip, .showTrigger])
        try equal(machine.phase, .desktopHidden)
        try equal(machine.setAutoHide(true), [], "redundant toggle is a no-op")
        try equal(machine.setAutoHide(false), [.cancelReveal, .cancelHide, .hideTrigger, .showStrip])
        try equal(machine.phase, .desktopPinned)
        _ = machine.setAutoHide(true)
        _ = machine.handle(.edgeEntered)
        _ = machine.handle(.revealTimeout)
        try equal(machine.phase, .revealed)
        try equal(machine.setAutoHide(false), [.cancelReveal, .cancelHide, .hideTrigger, .showStrip], "disabling while revealed pins the strip")
        try equal(machine.phase, .desktopPinned)

        var autoHidden = DockStateMachine(startsFullscreen: false, autoHide: true)
        _ = autoHidden.handle(.fullscreenChanged(true))
        try equal(autoHidden.phase, .fullscreenHidden)
        let exit = autoHidden.handle(.fullscreenChanged(false))
        try equal(autoHidden.phase, .desktopHidden, "exiting fullscreen with auto-hide returns to the hidden resting phase")
        try equal(exit, [.cancelReveal, .cancelHide, .hideTrigger, .hideStrip, .showTrigger])
    }),

    ("stateMachine.desktopPinnedHotkeyAndDismiss", {
        var machine = DockStateMachine(startsFullscreen: false)
        try equal(machine.phase, .desktopPinned)
        try equal(machine.handle(.edgeEntered), [], "edge hover ignored while pinned")
        try equal(machine.handle(.fullscreenChanged(false)), [], "redundant desktop notification ignored")
        let open = machine.handle(.hotkeyPressed)
        try equal(machine.phase, .expanded)
        try equal(open, [.hideStrip, .showPanel(focusSearch: true)])
        let close = machine.handle(.dismiss)
        try equal(machine.phase, .desktopPinned)
        try equal(close, [.cancelReveal, .cancelHide, .hidePanel, .showStrip])
        try equal(machine.handle(.dismiss), [], "dismiss while pinned is a no-op")
    }),

    ("stateMachine.fullscreenRevealHideAndPointerRecheck", {
        var machine = DockStateMachine(startsFullscreen: true)
        try equal(machine.phase, .fullscreenHidden)
        try equal(machine.handle(.edgeEntered), [.scheduleReveal(0.08)])
        try equal(machine.handle(.edgeExited), [.cancelReveal])
        try equal(machine.handle(.revealTimeout), [], "reveal timeout ignored after cancel")
        try equal(machine.phase, .fullscreenHidden)
        try equal(machine.handle(.edgeEntered), [.scheduleReveal(0.08)])
        try equal(machine.handle(.revealTimeout), [.cancelReveal, .showStrip])
        try equal(machine.phase, .revealed)
        try equal(machine.handle(.stripEntered), [.cancelHide])
        try equal(machine.handle(.stripExited), [.scheduleHide(0.45)])
        try equal(machine.handle(.hideTimeout(pointerInside: true)), [.cancelHide])
        try equal(machine.phase, .revealed, "pointer recheck keeps strip visible")
        try equal(machine.handle(.edgeExited), [.scheduleHide(0.45)])
        try equal(machine.handle(.hideTimeout(pointerInside: false)), [.cancelHide, .hideStrip])
        try equal(machine.phase, .fullscreenHidden)
    }),

    ("stateMachine.fullscreenClickAndOtherDockTakeover", {
        var machine = DockStateMachine(startsFullscreen: true)
        _ = machine.handle(.edgeEntered)
        _ = machine.handle(.revealTimeout)
        let click = machine.handle(.stripClicked)
        try equal(machine.phase, .expanded)
        try equal(click, [.cancelHide, .hideStrip, .showPanel(focusSearch: true)])
        let other = machine.handle(.otherDockExpanded)
        try equal(machine.phase, .fullscreenHidden)
        try equal(other, [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger])
        try equal(machine.handle(.otherDockExpanded), [], "no-op when already hidden")

        // Desktop dock: another dock opening only affects an expanded desktop dock.
        var desktop = DockStateMachine(startsFullscreen: false)
        _ = desktop.handle(.hotkeyPressed)
        let desktopTaken = desktop.handle(.otherDockExpanded)
        try equal(desktop.phase, .desktopPinned)
        try equal(desktopTaken, [.cancelReveal, .cancelHide, .hidePanel, .showStrip])
    }),

    ("stateMachine.fullscreenTransitionsBothWaysAndRevealedDismissal", {
        var machine = DockStateMachine(startsFullscreen: false)
        let enter = machine.handle(.fullscreenChanged(true))
        try equal(machine.phase, .fullscreenHidden)
        try equal(enter, [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger])
        try equal(machine.handle(.hotkeyPressed), [.cancelReveal, .showPanel(focusSearch: true)])
        try equal(machine.phase, .expanded)
        let exit = machine.handle(.fullscreenChanged(false))
        try equal(machine.phase, .desktopPinned)
        try equal(exit, [.cancelReveal, .cancelHide, .hideTrigger, .hideStrip, .hidePanel, .showStrip])

        var revealed = DockStateMachine(startsFullscreen: true)
        _ = revealed.handle(.edgeEntered)
        _ = revealed.handle(.revealTimeout)
        try equal(revealed.phase, .revealed)
        let exitRevealed = revealed.handle(.fullscreenChanged(false))
        try equal(revealed.phase, .desktopPinned)
        try equal(exitRevealed, [.cancelReveal, .cancelHide, .hideTrigger, .hideStrip, .showStrip])

        var expanded = DockStateMachine(startsFullscreen: true)
        _ = expanded.handle(.hotkeyPressed)
        try equal(expanded.phase, .expanded)
        let close = expanded.handle(.dismiss)
        try equal(expanded.phase, .fullscreenHidden)
        try equal(close, [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger])
        try equal(expanded.handle(.hotkeyPressed), [.cancelReveal, .showPanel(focusSearch: true)], "hotkey reopens from fullscreen hidden")
        try equal(expanded.handle(.hotkeyPressed), [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger], "hotkey toggles expanded closed")
    }),

    ("stateMachine.spaceSwitchCollapsesTransientSurfacesAndKeepsRestingPhases", {
        // Resting desktop dock: the Space switch keeps desktopPinned; the coordinator re-asserts
        // the strip window on the newly active Space.
        var pinned = DockStateMachine(startsFullscreen: false)
        try equal(pinned.handle(.spaceSwitched), [], "pinned desktop dock keeps its resting phase")
        try equal(pinned.phase, .desktopPinned)

        var hidden = DockStateMachine(startsFullscreen: false, autoHide: true)
        try equal(hidden.handle(.spaceSwitched), [], "auto-hidden desktop dock stays hidden")
        try equal(hidden.phase, .desktopHidden)

        var fullscreen = DockStateMachine(startsFullscreen: true)
        try equal(fullscreen.handle(.spaceSwitched), [], "full-screen hidden dock stays hidden")
        try equal(fullscreen.phase, .fullscreenHidden)

        // Desktop auto-hide revealed strip collapses on a Space switch and returns to hidden.
        _ = hidden.handle(.edgeEntered)
        _ = hidden.handle(.revealTimeout)
        _ = hidden.handle(.stripExited)
        try equal(hidden.phase, .revealed)
        try equal(hidden.handle(.spaceSwitched), [.cancelHide, .hideStrip])
        try equal(hidden.phase, .desktopHidden)

        // Expanded desktop panel collapses to the pinned strip (switching Space dismisses it).
        var expandedDesktop = DockStateMachine(startsFullscreen: false)
        _ = expandedDesktop.handle(.hotkeyPressed)
        try equal(expandedDesktop.phase, .expanded)
        try equal(expandedDesktop.handle(.spaceSwitched), [.cancelReveal, .cancelHide, .hidePanel, .showStrip])
        try equal(expandedDesktop.phase, .desktopPinned)

        // Expanded full-screen panel collapses to fullscreenHidden with the trigger restored.
        _ = fullscreen.handle(.hotkeyPressed)
        try equal(fullscreen.phase, .expanded)
        try equal(fullscreen.handle(.spaceSwitched), [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger])
        try equal(fullscreen.phase, .fullscreenHidden)

        // A revealed full-screen strip hides when switching to another Space without re-arming reveal.
        _ = fullscreen.handle(.edgeEntered)
        _ = fullscreen.handle(.revealTimeout)
        try equal(fullscreen.handle(.spaceSwitched), [.cancelHide, .hideStrip])
        try equal(fullscreen.phase, .fullscreenHidden)
    }),

    ("stateMachine.fullscreenUsesQuickMotionPolicyWhileDesktopKeepsConfiguredCadence", {
        // Policy: full-screen Spaces ignore the configured desktop delays.
        try equal(DockMotionPolicy.revealDelay(fullscreen: true, configured: 0.08), 0, "full-screen reveal starts immediately")
        try equal(DockMotionPolicy.hideDelay(fullscreen: true, configured: 0.45), 0.12, "full-screen hide uses the quick delay")
        try equal(DockMotionPolicy.revealDelay(fullscreen: false, configured: 0.08), 0.08, "desktop reveal keeps configured delay")
        try equal(DockMotionPolicy.hideDelay(fullscreen: false, configured: 0.45), 0.45, "desktop hide keeps configured delay")
        try equal(DockMotionPolicy.revealDelay(fullscreen: false, configured: -1), 0, "negative configured delays clamp to zero")

        // A full-screen dock feeds the policy delays into the state machine.
        var fullscreen = DockStateMachine(startsFullscreen: true)
        try equal(fullscreen.isFullscreen, true)
        try equal(
            fullscreen.handle(.edgeEntered, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleReveal(0)],
            "full-screen edge reveal has no delay"
        )
        try equal(fullscreen.handle(.revealTimeout), [.cancelReveal, .showStrip])
        try equal(
            fullscreen.handle(.edgeExited, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleHide(0.12)],
            "full-screen hide uses the quick delay"
        )
        try equal(fullscreen.handle(.hideTimeout(pointerInside: false)), [.cancelHide, .hideStrip])
        try equal(fullscreen.phase, .fullscreenHidden)

        // Desktop auto-hide keeps the previous cadence.
        var desktop = DockStateMachine(startsFullscreen: false, autoHide: true)
        try equal(desktop.isFullscreen, false)
        try equal(
            desktop.handle(.edgeEntered, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleReveal(0.08)]
        )
        try equal(desktop.handle(.revealTimeout), [.cancelReveal, .showStrip])
        try equal(
            desktop.handle(.stripExited, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleHide(0.45)]
        )

        // Entering full screen switches to the quick cadence; leaving restores the configured delays.
        var switching = DockStateMachine(startsFullscreen: false)
        _ = switching.handle(.fullscreenChanged(true))
        try equal(switching.isFullscreen, true)
        try equal(
            switching.handle(.edgeEntered, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleReveal(0)],
            "full-screen state selected after transition uses quick reveal"
        )
        _ = switching.handle(.fullscreenChanged(false))
        try equal(switching.isFullscreen, false)
        try equal(
            switching.handle(.edgeEntered, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [],
            "desktop pinned dock ignores edge hover after leaving full screen"
        )
        var autoDesktop = DockStateMachine(startsFullscreen: true, autoHide: true)
        _ = autoDesktop.handle(.fullscreenChanged(false))
        try equal(autoDesktop.isFullscreen, false)
        try equal(
            autoDesktop.handle(.edgeEntered, configuredRevealDelay: 0.08, configuredHideDelay: 0.45),
            [.scheduleReveal(0.08)],
            "leaving full screen restores the configured reveal delay"
        )
    }),

    ("stateMachine.edgeTriggerSuppressesStaleHoverUntilPointerExits", {
        var gate = EdgeTriggerGate()
        try check(gate.allowsEntry, "normal trigger allows edge entry")
        gate.triggerShown(pointerInside: false)
        try check(gate.allowsEntry, "showing the trigger with the pointer elsewhere keeps edge reveal armed")
        gate.triggerShown(pointerInside: true)
        try check(!gate.allowsEntry, "pointer already inside when the trigger appears is stale and must not reveal")
        gate.pointerExited()
        try check(gate.allowsEntry, "leaving the trigger re-arms edge reveal")
        gate.triggerShown(pointerInside: true)
        gate.triggerHidden()
        try check(gate.allowsEntry, "hiding the trigger clears suppression")
    }),

    // MARK: Fullscreen heuristic

    ("fullscreenHeuristic.matchesBuiltInFullscreenAndRejectsMaximized", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let helperFullscreen = WindowSnapshot(ownerPID: 900, ownerName: "FullscreenTest", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let result = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [helperFullscreen], displays: [primary], ownPID: 100)
        try equal(result, ["primary"], "39pt safe-area gap still counts as fullscreen")

        let maximized = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 40, width: 1800, height: 1062), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [maximized], displays: [primary], ownPID: 100), [], "maximized window stops above Dock")
    }),

    ("fullscreenHeuristic.activeSpaceFilterDropsWindowsLeftInInactiveSpaces", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        // A native full-screen app left running in its own Space. CGWindowList keeps reporting
        // its window as onscreen after switching to the desktop; AX only lists windows on the
        // active Space, so its AX window list is empty while the desktop is active.
        let fullscreen = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let desktopWindow = WindowSnapshot(ownerPID: 902, ownerName: "Notes", layer: 0, bounds: CGRect(x: 100, y: 100, width: 600, height: 400), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [fullscreen], displays: [primary], ownPID: 100), ["primary"], "geometry alone mistakes the inactive-Space window for the active full-screen Space")
        let dropped = FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [901: []])
        try equal(dropped, [], "window whose app has no AX windows on the active Space is dropped")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: dropped, displays: [primary], ownPID: 100), [], "desktop Space stays a desktop after the inactive-Space window is dropped")

        // Same app, full-screen window on the active Space: AX lists a matching frame.
        let kept = FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [901: [fullscreen.bounds]])
        try equal(kept, [fullscreen], "window on the active Space is kept")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: kept, displays: [primary], ownPID: 100), ["primary"], "active full-screen Space still hides the dock")

        // CG bounds and AX frames can differ by a few points; only clearly different frames are dropped.
        let nearFrame = CGRect(x: 2, y: 42, width: 1798, height: 1127)
        try equal(FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [901: [nearFrame]]), [fullscreen], "AX frame within tolerance still matches")
        let otherSpaceWindow = CGRect(x: 0, y: 40, width: 1800, height: 1062)
        try equal(FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [901: [otherSpaceWindow]]), [], "AX window at a different frame does not keep the off-Space window")

        // Missing AX data keeps the geometry fallback; other PIDs are untouched.
        try equal(FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [:]), [fullscreen], "no AX data keeps the geometry fallback")
        try equal(FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen, desktopWindow], axWindowsByPID: [902: [desktopWindow.bounds]]), [fullscreen, desktopWindow], "PIDs without an AX entry are untouched")

        // AX-opaque app (no AX windows even on its active Space) stays on the geometry fallback.
        try equal(FullscreenHeuristic.restrictingToActiveSpace(windows: [fullscreen], axWindowsByPID: [901: []], exemptPIDs: [901]), [fullscreen], "exempt apps keep the geometry fallback")

        // Single-display fallback without Accessibility: only the frontmost app's windows count.
        let front = FullscreenHeuristic.restrictingToFrontmostApp(windows: [fullscreen, desktopWindow], frontmostPID: 902)
        try equal(front, [desktopWindow], "non-AX fallback keeps only the frontmost app's windows")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: front, displays: [primary], ownPID: 100), [], "inactive-Space full-screen window does not hide the desktop without Accessibility")
        try equal(FullscreenHeuristic.restrictingToFrontmostApp(windows: [fullscreen], frontmostPID: nil), [fullscreen], "unknown frontmost app keeps the geometry fallback")
        try equal(FullscreenHeuristic.restrictingToFrontmostApp(windows: [fullscreen], frontmostPID: 901), [fullscreen], "frontmost full-screen app still hides the dock")
    }),

    ("fullscreenHeuristic.periodicScanHoldsTransientFullscreenExitUntilSpaceSettles", {
        let current: Set<String> = ["primary"]
        // A periodic 0.5s scan during the closing animation can see no full-screen window
        // because the green-button subrole flips before the Space switch completes.
        let held = FullscreenScanPolicy.resolve(current: current, scanned: [], reason: .periodic)
        try equal(held.applied, ["primary"], "periodic scan never drops a full-screen display")
        try check(held.heldRemoval, "held removal requests the grace-period rescan")

        // The Space-change scan (after the switch settles) applies the exit.
        let settled = FullscreenScanPolicy.resolve(current: current, scanned: [], reason: .spaceChange)
        try equal(settled.applied, [])
        try check(!settled.heldRemoval, "settled Space scan needs no fallback")

        // The grace fallback applies the exit even without a Space notification.
        let forced = FullscreenScanPolicy.resolve(current: current, scanned: [], reason: .forced)
        try equal(forced.applied, [])
        try check(!forced.heldRemoval, "forced rescan does not schedule another fallback")

        // Entering full screen is applied immediately on any scan.
        let entered = FullscreenScanPolicy.resolve(current: [], scanned: ["primary"], reason: .periodic)
        try equal(entered.applied, ["primary"])
        try check(!entered.heldRemoval, "entering full screen never holds")

        // Steady state: no removal, no hold.
        let steady = FullscreenScanPolicy.resolve(current: ["primary"], scanned: ["primary"], reason: .periodic)
        try equal(steady.applied, ["primary"])
        try check(!steady.heldRemoval, "a steady fullscreen scan requests no fallback")
    }),

    ("fullscreenHeuristic.zoomedFillWindowIsVetoedByGreenButtonSignal", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        // With the native Dock auto-hidden, a double-click fill/zoom window reaches the bottom edge
        // and geometry alone matches full screen (the reported bug).
        let zoomed = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 40, width: 1800, height: 1129), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [zoomed], displays: [primary], ownPID: 100), ["primary"], "geometry alone cannot tell fill from fullscreen")

        // AX says the green button is still in its normal (non-fullscreen) state -> veto.
        let zoomVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: CGRect(x: 0, y: 40, width: 1800, height: 1129), nativeFullscreen: false)
        let vetoed = FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [zoomVerdict])
        try check(vetoed.isEmpty, "zoomed/filled window is dropped")
        try check(
            FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [zoomVerdict], displays: [primary]).isEmpty,
            "zoomed/filled window stays vetoed when display geometry is supplied"
        )
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: vetoed, displays: [primary], ownPID: 100), [], "zoomed/filled window no longer hides LaunchDock")

        // Native full-screen Space: AX says true -> retained and still marks fullscreen.
        let native = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let nativeVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), nativeFullscreen: true)
        let keptNative = FullscreenHeuristic.verifyingNativeFullscreen(windows: [native], verdicts: [nativeVerdict])
        try equal(keptNative, [native], "native fullscreen window stays")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: keptNative, displays: [primary], ownPID: 100), ["primary"])

        // Unknown verdict, mismatched frame, or other PID never vetoes (geometry fallback remains).
        let unknownVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: zoomed.bounds, nativeFullscreen: nil)
        try equal(FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [unknownVerdict]), [zoomed], "unknown verdict keeps geometry fallback")
        let otherFrameVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: CGRect(x: 0, y: 0, width: 600, height: 400), nativeFullscreen: false)
        try equal(FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [otherFrameVerdict]), [zoomed], "frame mismatch does not veto")
        let otherPidVerdict = FullscreenWindowVerdict(ownerPID: 902, bounds: zoomed.bounds, nativeFullscreen: false)
        try equal(FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [otherPidVerdict]), [zoomed], "other process does not veto")
        let mixed = FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [
            zoomVerdict,
            FullscreenWindowVerdict(ownerPID: 901, bounds: zoomed.bounds, nativeFullscreen: true)
        ])
        try equal(mixed, [zoomed], "mixed evidence keeps the window conservatively")
    }),

    ("fullscreenHeuristic.staleGreenButtonOnRealFullscreenWindowStillHides", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        // Observed on Dia in a native full-screen Space: the window reaches the menu-bar band
        // (top gap 39pt vs 40pt reservation), but its green-button AX subrole stays
        // AXFullScreenButton instead of flipping to AXZoomButton.
        let diaFullscreen = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let staleVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: diaFullscreen.bounds, nativeFullscreen: false)
        let kept = FullscreenHeuristic.verifyingNativeFullscreen(windows: [diaFullscreen], verdicts: [staleVerdict], displays: [primary])
        try equal(kept, [diaFullscreen], "full-screen window covering the menu-bar band survives a stale AXFullScreenButton verdict")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: kept, displays: [primary], ownPID: 100), ["primary"], "Dia full screen still hides LaunchDock")

        // The same stale signal on a zoomed/fill window (below the menu bar) must still veto.
        let zoomed = WindowSnapshot(ownerPID: 901, ownerName: "Dia", layer: 0, bounds: CGRect(x: 0, y: 40, width: 1800, height: 1129), isOnscreen: true)
        let zoomVerdict = FullscreenWindowVerdict(ownerPID: 901, bounds: zoomed.bounds, nativeFullscreen: false)
        try check(
            FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed], verdicts: [zoomVerdict], displays: [primary]).isEmpty,
            "a zoomed window that stops at visibleFrame stays vetoed"
        )

        // Notchless/external full screen reaches the physical top edge (top gap 0) and is kept.
        let external = ScreenGeometry(uuid: "external", name: "External", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        let extFull = WindowSnapshot(ownerPID: 902, ownerName: "Game", layer: 0, bounds: CGRect(x: -437, y: -1440, width: 2560, height: 1440), isOnscreen: true)
        let extVerdict = FullscreenWindowVerdict(ownerPID: 902, bounds: extFull.bounds, nativeFullscreen: false)
        try equal(
            FullscreenHeuristic.verifyingNativeFullscreen(windows: [extFull], verdicts: [extVerdict], displays: [external]),
            [extFull],
            "notchless full screen covering the physical top edge survives a stale verdict"
        )
    }),

    ("fullscreenHeuristic.greenButtonSubroleSignal", {
        try check(FullscreenButtonSignal.isNativeFullscreen(subrole: "AXZoomButton") == true, "AXZoomButton subrole means native full screen")
        try check(FullscreenButtonSignal.isNativeFullscreen(subrole: "AXFullScreenButton") == false, "AXFullScreenButton subrole means not full screen (normal or zoomed/filled)")
        try check(FullscreenButtonSignal.isNativeFullscreen(subrole: nil) == nil, "missing subrole stays undetermined")
        try check(FullscreenButtonSignal.isNativeFullscreen(subrole: "AXMinimizeButton") == nil, "unexpected subrole stays undetermined")
    }),

    ("fullscreenHeuristic.filtersOwnDockAndPartialWindows", {
        let primary = ScreenGeometry(uuid: "primary", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let cases: [(String, WindowSnapshot)] = [
            ("own window", WindowSnapshot(ownerPID: 100, ownerName: "LaunchDock", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1169), isOnscreen: true)),
            ("dock layer", WindowSnapshot(ownerPID: 200, ownerName: "Dock", layer: 20, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1169), isOnscreen: true)),
            ("ignored owner", WindowSnapshot(ownerPID: 201, ownerName: "Window Server", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1169), isOnscreen: true)),
            ("too narrow", WindowSnapshot(ownerPID: 202, ownerName: "App", layer: 0, bounds: CGRect(x: 10, y: 39, width: 1790, height: 1130), isOnscreen: true)),
            ("too low", WindowSnapshot(ownerPID: 203, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 60, width: 1800, height: 1109), isOnscreen: true)),
            ("offscreen", WindowSnapshot(ownerPID: 204, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: false))
        ]
        for (label, window) in cases {
            let found = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [window], displays: [primary], ownPID: 100)
            try check(found.isEmpty, "should not match \(label)")
        }
    }),

    ("fullscreenHeuristic.regularOwnerAllowListIgnoresBackgroundHelperWindows", {
        let primary = ScreenGeometry(uuid: "primary", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let larkHelper = WindowSnapshot(ownerPID: 500, ownerName: "Lark Helper", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1169), isOnscreen: true)
        let fullscreenApp = WindowSnapshot(ownerPID: 501, ownerName: "Safari", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let unfiltered = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [larkHelper], displays: [primary], ownPID: 100)
        try equal(unfiltered, ["primary"], "without an owner allow-list the helper's large window matches")
        let filteredOut = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [larkHelper], displays: [primary], ownPID: 100, ownerPIDs: [501])
        try equal(filteredOut, [], "regular-only allow-list ignores accessory helper windows")
        let filteredIn = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [larkHelper, fullscreenApp], displays: [primary], ownPID: 100, ownerPIDs: [501])
        try equal(filteredIn, ["primary"], "a regular app's full-screen window still matches even when not frontmost")
    }),

    ("fullscreenHeuristic.candidateOwnerPIDsFiltersByFullDisplayGeometry", {
        let primary = ScreenGeometry(uuid: "primary", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let fullscreen = WindowSnapshot(ownerPID: 501, ownerName: "Safari", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 1130), isOnscreen: true)
        let normal = WindowSnapshot(ownerPID: 502, ownerName: "Notes", layer: 0, bounds: CGRect(x: 100, y: 100, width: 800, height: 600), isOnscreen: true)
        let own = WindowSnapshot(ownerPID: 100, ownerName: "LaunchDock", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1169), isOnscreen: true)
        let candidates = FullscreenHeuristic.candidateOwnerPIDs(windows: [fullscreen, normal, own], displays: [primary], ownPID: 100)
        try equal(candidates, [501], "only the full-display window owner needs an activation-policy lookup")
    }),

    ("fullscreenHeuristic.externalDisplayAndMultiDisplay", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let external = ScreenGeometry(uuid: "external", name: "HP", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        let extFull = WindowSnapshot(ownerPID: 300, ownerName: "Safari", layer: 0, bounds: CGRect(x: -437, y: -1440, width: 2560, height: 1440), isOnscreen: true)
        let result = FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [extFull], displays: [primary, external], ownPID: 100)
        try equal(result, ["external"])
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [], displays: [primary, external], ownPID: 100), [])
    }),

    ("fullscreenHeuristic.chromiumSplitFullscreenWindowsDetectFullscreen", {
        // Observed on macOS 27.2.1: Google Chrome native full screen on the 1800x1169 built-in
        // display splits into full-width layer-0 windows — tab strip at y=39..86, an auxiliary
        // strip at y=39..154 and the content window starting at y=86 — so no single window
        // starts within the allowed top gap (safeAreaTop 38 + 6). The owner's union covers it.
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let tabStrip = WindowSnapshot(ownerPID: 10489, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 47), isOnscreen: true)
        let auxStrip = WindowSnapshot(ownerPID: 10489, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 115), isOnscreen: true)
        let content = WindowSnapshot(ownerPID: 10489, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: 0, y: 86, width: 1800, height: 1083), isOnscreen: true)
        let windows = [tabStrip, auxStrip, content]
        try check(!FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [content], displays: [primary], ownPID: 100).contains("primary"), "the content window alone leaves an 86pt top gap and fails single-window geometry")
        try equal(FullscreenHeuristic.candidateOwnerPIDs(windows: windows, displays: [primary], ownPID: 100), [10489], "split full-screen windows nominate their owner")
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: windows, displays: [primary], ownPID: 100), ["primary"])
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: windows, displays: [primary], ownPID: 100, ownerPIDs: [10489]), ["primary"], "regular owner allow-list keeps the split full-screen app")

        // AX verification: the content window reports AXZoomButton (native full screen), toolbar
        // windows expose no green button -> nil verdict -> all retained and still detected.
        let verdicts = [
            FullscreenWindowVerdict(ownerPID: 10489, bounds: tabStrip.bounds, nativeFullscreen: nil),
            FullscreenWindowVerdict(ownerPID: 10489, bounds: content.bounds, nativeFullscreen: true)
        ]
        let verified = FullscreenHeuristic.verifyingNativeFullscreen(windows: windows, verdicts: verdicts)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: verified, displays: [primary], ownPID: 100, ownerPIDs: [10489]), ["primary"])

        // Vetoed ordinary window: a zoomed/filled window touching the bottom edge plus a sibling
        // full-width infobar matches geometry alone, but AX positively identifies the main window
        // as not full screen -> dropped; the unknown sibling band must not rescue coverage.
        let zoomed = WindowSnapshot(ownerPID: 10489, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: 0, y: 40, width: 1800, height: 1129), isOnscreen: true)
        let infobar = WindowSnapshot(ownerPID: 10489, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: 0, y: 40, width: 1800, height: 53), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [zoomed, infobar], displays: [primary], ownPID: 100), ["primary"], "geometry alone matches before AX verification")
        let veto = [
            FullscreenWindowVerdict(ownerPID: 10489, bounds: zoomed.bounds, nativeFullscreen: false),
            FullscreenWindowVerdict(ownerPID: 10489, bounds: infobar.bounds, nativeFullscreen: nil)
        ]
        let vetoedWindows = FullscreenHeuristic.verifyingNativeFullscreen(windows: [zoomed, infobar], verdicts: veto)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: vetoedWindows, displays: [primary], ownPID: 100), [], "unknown sibling windows must not rescue a vetoed content window")
    }),

    ("fullscreenHeuristic.collectiveCoverageRequiresSameOwnerFullWidthAndContinuousBands", {
        let primary = ScreenGeometry(uuid: "primary", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        // Half-width side-by-side windows of one app: neither spans the display width.
        let left = WindowSnapshot(ownerPID: 700, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 39, width: 900, height: 1130), isOnscreen: true)
        let right = WindowSnapshot(ownerPID: 700, ownerName: "App", layer: 0, bounds: CGRect(x: 900, y: 39, width: 900, height: 1130), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [left, right], displays: [primary], ownPID: 100), [], "tiled half-width windows are not full screen")

        // Full-width bands with a vertical hole between them.
        let top = WindowSnapshot(ownerPID: 701, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 500), isOnscreen: true)
        let bottom = WindowSnapshot(ownerPID: 701, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 600, width: 1800, height: 569), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [top, bottom], displays: [primary], ownPID: 100), [], "a vertical hole between bands is not full screen")

        // Sibling windows from different processes never combine.
        let headerOther = WindowSnapshot(ownerPID: 702, ownerName: "AppA", layer: 0, bounds: CGRect(x: 0, y: 39, width: 1800, height: 47), isOnscreen: true)
        let contentOther = WindowSnapshot(ownerPID: 703, ownerName: "AppB", layer: 0, bounds: CGRect(x: 0, y: 86, width: 1800, height: 1083), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [headerOther, contentOther], displays: [primary], ownPID: 100), [], "windows from different processes never combine")

        // A band starting below the allowed top gap is rejected even when it reaches the bottom.
        let lowTop = WindowSnapshot(ownerPID: 704, ownerName: "App", layer: 0, bounds: CGRect(x: 0, y: 100, width: 1800, height: 1069), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [lowTop], displays: [primary], ownPID: 100), [], "a band starting below the allowed top gap is rejected")
    }),

    ("fullscreenHeuristic.collectiveCoverageOnExternalDisplayWithNegativeCoordinates", {
        let primary = ScreenGeometry(uuid: "primary", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let external = ScreenGeometry(uuid: "external", name: "HP", frame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), visibleFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1440), safeAreaTop: 0, isBuiltin: false, isPrimary: false, cgFrame: CGRect(x: -437, y: -1440, width: 2560, height: 1440))
        let tabStrip = WindowSnapshot(ownerPID: 800, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: -437, y: -1440, width: 2560, height: 47), isOnscreen: true)
        let content = WindowSnapshot(ownerPID: 800, ownerName: "Google Chrome", layer: 0, bounds: CGRect(x: -437, y: -1393, width: 2560, height: 1393), isOnscreen: true)
        try equal(FullscreenHeuristic.fullscreenDisplayUUIDs(windows: [tabStrip, content], displays: [primary, external], ownPID: 100), ["external"])
    }),

    // MARK: Accessibility pure logic

    ("accessibility.clickResolverMatchesSystemDockBehavior", {
        try equal(DockClickResolver.intent(isRunning: false, isActive: false, axTrusted: false), .launch)
        try equal(DockClickResolver.intent(isRunning: false, isActive: false, axTrusted: true), .launch)
        try equal(DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: false), .noop, "minimize requires Accessibility")
        try equal(DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: true), .minimize)
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: true, windowState: .visibleWindows),
            .minimize
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: true, windowState: .unknown),
            .minimize,
            "unreadable AX state keeps the old minimize attempt"
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: true, windowState: .allMinimized),
            .activateAndRestore,
            "second click on a still-active app with minimized windows restores them"
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: true, windowState: .noWindows),
            .reopen,
            "active app with no windows is reopened so a window reappears"
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: false, axTrusted: true, windowState: .noWindows),
            .reopen,
            "backgrounded app with closed windows must reopen instead of only activating"
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: false, windowState: .noWindows),
            .noop,
            "window state is unavailable without Accessibility"
        )
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: true, axTrusted: false, windowState: .allMinimized),
            .noop,
            "restore still requires Accessibility"
        )
        try equal(DockClickResolver.intent(isRunning: true, isActive: false, axTrusted: false), .activate)
        try equal(DockClickResolver.intent(isRunning: true, isActive: false, axTrusted: true), .activateAndRestore)
        try equal(
            DockClickResolver.intent(isRunning: true, isActive: false, axTrusted: true, windowState: .visibleWindows),
            .activateAndRestore
        )
        try equal(AccessibilityService.statusLabelAttribute as String, "AXStatusLabel")
    }),

    ("accessibility.windowStateClassificationIsConservative", {
        typealias Classifier = DockWindowStateClassifier
        try equal(Classifier.classify(windowCount: nil, visible: 0, minimized: 0, unreadable: 0), .unknown, "failed window-list read is unknown, not noWindows")
        try equal(Classifier.classify(windowCount: 0, visible: 0, minimized: 0, unreadable: 0), .noWindows)
        try equal(Classifier.classify(windowCount: 2, visible: 2, minimized: 0, unreadable: 0), .visibleWindows)
        try equal(Classifier.classify(windowCount: 3, visible: 1, minimized: 1, unreadable: 1), .visibleWindows, "one readable visible window is enough to keep minimize")
        try equal(Classifier.classify(windowCount: 2, visible: 0, minimized: 2, unreadable: 0), .allMinimized)
        try equal(Classifier.classify(windowCount: 3, visible: 0, minimized: 2, unreadable: 1), .unknown, "an unreadable window may be visible; never claim all minimized")
        try equal(Classifier.classify(windowCount: 1, visible: 0, minimized: 0, unreadable: 1), .unknown)
        try equal(Classifier.classify(windowCount: 1, visible: 0, minimized: 0, unreadable: 0), .unknown)
    }),

    ("accessibility.settingsLinkOpensAccessibilityPaneWithFallback", {
        let urls = AccessibilityPermission.settingsURLStrings
        try equal(urls.count, 2, "one modern deep link plus one legacy fallback")
        try check(urls[0].contains("com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"), "modern Privacy & Security pane link comes first")
        try check(urls[1].contains("com.apple.preference.security?Privacy_Accessibility"), "legacy Security pane link stays as fallback")

        var opened: [String] = []
        let firstSucceeded = AccessibilityPermission.openSettings { url in
            opened.append(url.absoluteString)
            return true
        }
        try equal(firstSucceeded, true)
        try equal(opened, [urls[0]], "stops after the first accepted link")

        var fallbackAttempts: [String] = []
        let fallbackSucceeded = AccessibilityPermission.openSettings { url in
            fallbackAttempts.append(url.absoluteString)
            return url.absoluteString == urls[1]
        }
        try equal(fallbackSucceeded, true)
        try equal(fallbackAttempts, [urls[0], urls[1]], "falls back to the legacy link when the modern link is rejected")

        var rejectedAttempts: [String] = []
        let rejected = AccessibilityPermission.openSettings { url in
            rejectedAttempts.append(url.absoluteString)
            return false
        }
        try equal(rejected, false)
        try equal(rejectedAttempts, urls, "reports failure after every link is rejected")
    }),

    // MARK: AppScanner

    ("scanner.findsAppsSkipsBackgroundAppsAndScansOneVendorLevel", {
        let root = tempDirectory("scanner")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Alpha", bundleID: "com.example.alpha")
        makeAppBundle(in: root, name: "Hidden Helper", bundleID: "com.example.helper", background: true)
        makeAppBundle(in: root, vendor: "Vendor", name: "Beta", bundleID: "com.example.beta")
        makeAppBundle(in: root, vendor: "Vendor", name: "Nested", bundleID: "com.example.alpha") // duplicate bundle id
        let apps = AppScanner(roots: [root], systemBundles: []).scan()
        try equal(apps.map(\.bundleID), ["com.example.alpha", "com.example.beta"])
        try equal(apps.first { $0.bundleID == "com.example.alpha" }?.name, "Alpha")
        let withBackground = AppScanner(roots: [root], systemBundles: [], includeBackgroundApps: true).scan()
        try check(withBackground.contains { $0.bundleID == "com.example.helper" }, "includeBackgroundApps exposes LSUIElement bundles")
    }),

    ("scanner.walksDeeplyNestedVendorFoldersAndSymlinkLoops", {
        let root = tempDirectory("scanner-nested")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Deep", bundleID: "com.example.deep")
        makeAppBundle(in: root, vendor: "Vendor/Suite", name: "Nested", bundleID: "com.example.nested")
        makeAppBundle(in: root, vendor: "Chrome Apps.localized", name: "Web", bundleID: "com.example.web")
        // A symlinked folder back to the root must not loop or duplicate entries.
        try? FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Loop", isDirectory: true),
            withDestinationURL: root
        )
        let apps = AppScanner(roots: [root], systemBundles: []).scan()
        try equal(Set(apps.map(\.bundleID)), Set(["com.example.deep", "com.example.nested", "com.example.web"]))
    }),

    ("scanner.excludesNativeSystemLauncherApp", {
        let root = tempDirectory("scanner-native-launcher")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Apps", bundleID: SystemApps.nativeLauncherBundleID)
        makeAppBundle(in: root, name: "Alpha", bundleID: "com.example.alpha")
        try equal(SystemApps.nativeLauncherBundleID, "com.apple.apps.launcher")
        let apps = AppScanner(roots: [root], systemBundles: []).scan()
        try equal(apps.map(\.bundleID), ["com.example.alpha"], "Apple's system launcher is not scanned into the library")
    }),

    ("scanner.backgroundAppsReachLibrarySearchAndLeaveWhenExcluded", {
        let root = tempDirectory("scanner-background")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Alpha", bundleID: "com.example.alpha")
        makeAppBundle(in: root, name: "LaunchDock", bundleID: "com.launchdock.app", background: true)

        let normalOnly = AppScanner(roots: [root], systemBundles: []).scan()
        try equal(normalOnly.map(\.bundleID), ["com.example.alpha"], "default scan hides LSUIElement apps")
        let launchDockPath = root.appendingPathComponent("LaunchDock.app").path
        try check(AppScanner.isBackgroundApp(atPath: launchDockPath), "helper detects LSUIElement bundle")
        try check(!AppScanner.isBackgroundApp(atPath: root.appendingPathComponent("Alpha.app").path), "helper ignores regular bundle")

        let withBackground = AppScanner(roots: [root], systemBundles: [], includeBackgroundApps: true).scan()
        var library = AppLibrary.empty
        LibraryOps.merge(scanned: withBackground, into: &library)
        let hits = LibrarySearch.search(library: library, query: "launch")
        try equal(hits.map(\.appID), ["com.launchdock.app"], "search finds background app once included")
        try equal(hits.first?.name, "LaunchDock")

        // With the setting off, the rescan excludes background apps; the still-installed background
        // app leaves the library instead of lingering as missing.
        let removal = LibraryOps.merge(scanned: normalOnly, into: &library)
        try equal(removal.newlyMissing, [], "an installed app excluded by the scan is not marked missing")
        let removed = LibraryOps.removeBackgroundAppsFromLibrary(&library)
        try equal(removed, ["com.launchdock.app"])
        try check(library.apps["com.launchdock.app"] == nil, "excluded background app removed from library")
        try check(!library.pages.flatMap { $0 }.contains(.app("com.launchdock.app")), "page reference removed")
        try check(LibrarySearch.search(library: library, query: "launch").isEmpty, "search no longer returns it")

        // A bundle that is actually gone from disk stays behind as missing.
        try FileManager.default.removeItem(at: root.appendingPathComponent("Alpha.app"))
        let goneScan = AppScanner(roots: [root], systemBundles: []).scan()
        LibraryOps.merge(scanned: goneScan, into: &library)
        try equal(LibraryOps.removeBackgroundAppsFromLibrary(&library), [], "truly missing app is not mistaken for background")
        try check(library.apps["com.example.alpha"]?.isMissing == true, "deleted app still marked missing")
    }),

    ("scanner.appNamesFollowSelectedLanguage", {
        let root = tempDirectory("scanner-localized")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Books", bundleID: "com.example.books", localizations: [
            "zh-Hans": ["CFBundleDisplayName": "图书", "CFBundleName": "图书"],
            "zh-Hant": ["CFBundleDisplayName": "書籍", "CFBundleName": "書籍"]
        ])
        makeAppBundle(in: root, name: "Calendar", bundleID: "com.example.calendar", loctable: [
            "zh_CN": ["CFBundleDisplayName": "日历", "CFBundleName": "日历"],
            "en": ["CFBundleDisplayName": "Calendar", "CFBundleName": "Calendar"]
        ])
        makeAppBundle(in: root, name: "Doubao", bundleID: "com.example.doubao", localizations: [
            "zh_CN": ["CFBundleDisplayName": "豆包", "CFBundleName": "豆包"]
        ])
        makeAppBundle(in: root, name: "Plain", bundleID: "com.example.plain")

        let english = AppScanner(roots: [root], systemBundles: [], language: .english).scan()
        let englishNames = Dictionary(uniqueKeysWithValues: english.map { ($0.bundleID, $0.name) })
        try equal(englishNames["com.example.books"], "Books")
        try equal(englishNames["com.example.calendar"], "Calendar")
        try equal(englishNames["com.example.doubao"], "Doubao", "app without English localization keeps base name")
        try equal(englishNames["com.example.plain"], "Plain")

        let chinese = AppScanner(roots: [root], systemBundles: [], language: .simplifiedChinese).scan()
        let chineseNames = Dictionary(uniqueKeysWithValues: chinese.map { ($0.bundleID, $0.name) })
        try equal(chineseNames["com.example.books"], "图书", "zh-Hans InfoPlist.strings wins over zh-Hant")
        try equal(chineseNames["com.example.calendar"], "日历", "InfoPlist.loctable zh_CN entry is used")
        try equal(chineseNames["com.example.doubao"], "豆包", "zh_CN InfoPlist.strings alias is used")
        try equal(chineseNames["com.example.plain"], "Plain", "unlocalized app keeps base name")

        var library = AppLibrary.empty
        LibraryOps.merge(scanned: english, into: &library)
        try equal(AppDisplayName.updateLibraryNames(&library, language: .simplifiedChinese), 3)
        try equal(library.apps["com.example.books"]?.name, "图书")
        try equal(LibrarySearch.search(library: library, query: "图书").map(\.appID), ["com.example.books"], "search matches localized name")
        try equal(AppDisplayName.updateLibraryNames(&library, language: .english), 3, "switching back restores base names")
        try equal(library.apps["com.example.doubao"]?.name, "Doubao")
        try equal(library.apps["com.example.calendar"]?.name, "Calendar")
    }),

    ("scanner.systemBundlesCoverFinderOutsideRoots", {
        let root = tempDirectory("scanner-system-root")
        let coreServices = tempDirectory("scanner-system-coreservices")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: coreServices)
        }
        makeAppBundle(in: root, name: "Alpha", bundleID: "com.example.alpha")
        makeAppBundle(in: coreServices, name: "Finder", bundleID: "com.apple.finder", loctable: [
            "zh_CN": ["CFBundleDisplayName": "访达", "CFBundleName": "访达"],
            "en": ["CFBundleDisplayName": "Finder", "CFBundleName": "Finder"]
        ])
        let finderURL = coreServices.appendingPathComponent("Finder.app", isDirectory: true)

        // Regular roots alone never see Finder: it lives in CoreServices, outside every scanned root.
        let rootsOnly = AppScanner(roots: [root], systemBundles: [], language: .simplifiedChinese).scan()
        try check(!rootsOnly.contains { $0.bundleID == SystemApps.finderBundleID }, "Finder is not under a regular scan root")

        let chinese = AppScanner(roots: [root], systemBundles: [finderURL], language: .simplifiedChinese).scan()
        try equal(Set(chinese.map(\.bundleID)), Set([SystemApps.finderBundleID, "com.example.alpha"]))
        try check(
            chinese.contains { $0.bundleID == SystemApps.finderBundleID && $0.name == "访达" && $0.path == finderURL.path },
            "system bundle is scanned with its localized display name"
        )

        let english = AppScanner(roots: [root], systemBundles: [finderURL], language: .english).scan()
        try equal(english.first { $0.bundleID == SystemApps.finderBundleID }?.name, "Finder")

        // A copy inside a scanned root must not duplicate the explicit system entry.
        makeAppBundle(in: root, name: "Finder Copy", bundleID: SystemApps.finderBundleID)
        let deduped = AppScanner(roots: [root], systemBundles: [finderURL], language: .english).scan()
        try equal(deduped.filter { $0.bundleID == SystemApps.finderBundleID }.count, 1)

        // Production wiring points at Finder's real CoreServices bundle.
        try equal(AppScanner.defaultSystemBundles, [SystemApps.finderBundleURL])
        try equal(SystemApps.finderBundleURL.path, "/System/Library/CoreServices/Finder.app")
    }),

    ("library.finderJoinsPagesSearchAndDockAsOrdinaryApp", {
        let scanned = [
            ScannedApp(bundleID: SystemApps.finderBundleID, name: "访达", path: SystemApps.finderPath, isSystem: true),
            ScannedApp(bundleID: "com.example.alpha", name: "Alpha", path: "/Applications/Alpha.app", isSystem: false)
        ]
        var library = AppLibrary.empty
        LibraryOps.merge(scanned: scanned, into: &library)
        try equal(library.apps[SystemApps.finderBundleID]?.name, "访达")
        try check(library.pages.flatMap { $0 }.contains(.app(SystemApps.finderBundleID)), "Finder is a regular page tile")
        try equal(LibrarySearch.search(library: library, query: "访达").map(\.appID), [SystemApps.finderBundleID])
        try equal(LibrarySearch.search(library: library, query: "finder").map(\.appID), [SystemApps.finderBundleID], "bundle ID stays searchable in English")

        // Pinned Finder is normalized, reordered, and unpinned like any other app (no fixed prefix).
        var doc = ConfigDocument(library: library)
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(edge: .bottom, pinned: [.app(SystemApps.finderBundleID), .app("com.example.alpha")])
        ])
        let normalized = ConfigValidator.normalized(doc)
        try equal(normalized.displays["d"]?.docks.first?.pinned, [.app(SystemApps.finderBundleID), .app("com.example.alpha")])
        var pins = normalized.displays["d"]?.docks.first?.pinned ?? []
        try check(PinnedReorder.move(&pins, from: 0, to: 1), "Finder reorders like an ordinary pinned app")
        try equal(pins, [.app("com.example.alpha"), .app(SystemApps.finderBundleID)])

        var unpinned = ConfigDocument(library: library)
        unpinned.displays["d"] = DisplayProfile(displayUUID: "d", docks: [DockConfig(edge: .bottom, pinned: [.launcher])])
        let normalizedUnpinned = ConfigValidator.normalized(unpinned)
        try check(!(normalizedUnpinned.displays["d"]?.docks.first?.pinned.contains(.app(SystemApps.finderBundleID)) ?? true), "Finder is not forced back into the dock")
        try check(normalizedUnpinned.library.pages.flatMap { $0 }.contains(.app(SystemApps.finderBundleID)), "unpinned Finder stays in the library")
    }),

    ("systemApps.finderActivationAndMenuRules", {
        try check(SystemApps.isFinder("com.apple.finder"), "Finder bundle ID recognized")
        try check(!SystemApps.isFinder("com.example.alpha"), "other bundle IDs are not Finder")
        try check(SystemApps.requiresReopen("com.apple.finder"), "Finder clicks route through LaunchServices reopen")
        try check(!SystemApps.requiresReopen("com.example.alpha"), "ordinary apps keep plain activation")
        try check(!SystemApps.supportsHideQuit("com.apple.finder"), "Finder cannot be hidden or quit")
        try check(SystemApps.supportsHideQuit("com.example.alpha"), "ordinary apps keep hide and quit")
    }),

    // MARK: Launchpad importer

    ("importer.readsLegacySchemaFoldersPagesAndApps", {
        let dir = tempDirectory("importer")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("db")
        let sql = """
        CREATE TABLE dbinfo (key VARCHAR, value VARCHAR);
        CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
        CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR);
        CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR);
        INSERT INTO items VALUES (1, 'ROOTPAGE', 0, 1, 0, 0);
        INSERT INTO items VALUES (2, 'HOLDINGPAGE', 0, 3, 1, 0);
        INSERT INTO items VALUES (10, 'PAGE-1', 0, 3, 1, 1);
        INSERT INTO items VALUES (11, 'UUID-11', 0, 4, 10, 0);
        INSERT INTO items VALUES (12, 'UUID-12', 0, 4, 10, 1);
        INSERT INTO items VALUES (20, 'UUID-20', 0, 2, 10, 2);
        INSERT INTO items VALUES (21, 'UUID-21', 0, 3, 20, 0);
        INSERT INTO items VALUES (22, 'UUID-22', 0, 4, 21, 0);
        INSERT INTO items VALUES (23, 'UUID-23', 0, 4, 21, 1);
        INSERT INTO items VALUES (30, 'PAGE-2', 0, 3, 1, 2);
        INSERT INTO items VALUES (31, 'UUID-31', 0, 4, 30, 0);
        INSERT INTO apps VALUES (11, 'Safari', 'com.apple.Safari', '');
        INSERT INTO apps VALUES (12, 'Notes', 'com.apple.Notes', '');
        INSERT INTO apps VALUES (22, 'Terminal', 'com.apple.Terminal', '');
        INSERT INTO apps VALUES (23, 'Calculator', 'com.apple.calculator', '');
        INSERT INTO apps VALUES (31, 'Example', 'com.example.app', '');
        INSERT INTO groups VALUES (20, 0, '工具');
        """
        try makeSQLite(at: dbURL, sql: sql)
        let before = try Data(contentsOf: dbURL)
        let library = try LaunchpadImporter().importLibrary(from: dbURL)
        let after = try Data(contentsOf: dbURL)
        try equal(before, after, "importer must not write to the legacy database")
        try equal(library.pages.count, 2)
        try equal(library.apps.count, 5)
        try equal(library.apps["com.apple.Safari"]?.name, "Safari")
        try equal(library.apps["com.example.app"]?.isSystem, false)
        guard case .app(let first) = library.pages[0][0], case .app(let second) = library.pages[0][1], case .folder(let folderID) = library.pages[0][2] else {
            throw TestFailure(description: "unexpected first page structure: \(library.pages[0])")
        }
        try equal(first, "com.apple.Safari")
        try equal(second, "com.apple.Notes")
        try equal(library.folders[folderID]?.name, "工具")
        try equal(library.folders[folderID]?.appIDs, ["com.apple.Terminal", "com.apple.calculator"])
        try equal(library.pages[1], [.app("com.example.app")])
    }),

    ("importer.reportsMissingDatabaseUnsupportedSchemaAndEmptyLayout", {
        let dir = tempDirectory("importer-errors")
        defer { try? FileManager.default.removeItem(at: dir) }
        let importer = LaunchpadImporter()
        do {
            _ = try importer.importLibrary(from: dir.appendingPathComponent("nope"))
            throw TestFailure(description: "expected databaseNotFound")
        } catch let error as LaunchpadImportError {
            try equal(error, .databaseNotFound)
        }

        let wrong = dir.appendingPathComponent("wrong")
        try makeSQLite(at: wrong, sql: "CREATE TABLE something (id INTEGER);")
        do {
            _ = try importer.importLibrary(from: wrong)
            throw TestFailure(description: "expected unsupportedSchema")
        } catch let error as LaunchpadImportError {
            if case .unsupportedSchema = error {} else { throw TestFailure(description: "wrong error: \(error)") }
        }

        let empty = dir.appendingPathComponent("empty")
        try makeSQLite(at: empty, sql: """
        CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
        CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR);
        INSERT INTO items VALUES (1, 'ROOTPAGE', 0, 1, 0, 0);
        """)
        do {
            _ = try importer.importLibrary(from: empty)
            throw TestFailure(description: "expected emptyLayout")
        } catch let error as LaunchpadImportError {
            try equal(error, .emptyLayout)
        }
    }),

    ("importer.readsRealLegacyDatabaseIfPresent", {
        let url = LaunchpadImporter.defaultDatabaseURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("      (skipped: no legacy Launchpad database on this machine)")
            return
        }
        let library = try LaunchpadImporter().importLibrary(from: url)
        try check(!library.pages.isEmpty, "real database yields pages")
        try check(library.apps.count > 0, "real database yields apps")
        try check(library.apps.values.contains { $0.bundleID.hasPrefix("com.apple.") }, "real database includes system apps")
        let folderCount = library.folders.count
        print("      (real database: \(library.apps.count) apps, \(library.pages.count) pages, \(folderCount) folders)")
    }),

    // MARK: Hotkey presets

    ("hotkey.presetsAreUniqueAndIncludeDefault", {
        let presets = HotkeyConfig.presets
        try equal(presets.count, 4)
        let keys = Set(presets.map { "\($0.keyCode):\($0.modifiers)" })
        try equal(keys.count, presets.count, "presets must be distinct")
        let labels = Set(presets.map(\.displayString))
        try equal(labels.count, presets.count, "display strings must be distinct")
        try check(presets.contains { $0.keyCode == HotkeyConfig.defaultHotkey.keyCode && $0.modifiers == HotkeyConfig.defaultHotkey.modifiers }, "default hotkey must be a preset")
        try equal(presets[0].displayString, "⌃⌥Space")
        try equal(presets[2].displayString, "⌃⌥L")
        try check(presets.allSatisfy { $0.enabled && $0.modifiers != 0 }, "presets enabled with modifiers")
    }),

    // MARK: Deep hide native Dock (engine with injected failures; never touches real preferences)

    ("deepHide.enableBacksUpAndDisableRestoresOriginalPreferences", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false, "autohide-delay": 0.5]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())

        try check(engine.setEnabled(true) == nil, "enable succeeds")
        try equal(engine.enabled, true)
        try check(engine.hasPendingBackup, "backup created")
        guard case .data(let data) = backend.backupFile else {
            throw TestFailure(description: "expected backup data to be written")
        }
        let saved = try JSONDecoder().decode(DeepDockHiderEngine.Backup.self, from: data)
        try equal(saved.autohide, false)
        try equal(saved.autohideDelay, 0.5)
        try check(saved.autohideTimeModifier == nil, "absent key stays nil in backup")
        try equal(backend.domain["autohide"] as? Bool, true)
        try equal(backend.domain["autohide-delay"] as? Double, 1000.0)
        // autohide-time-modifier multiplies the reveal delay: 0 would zero the 1000s delay and
        // let the native Dock pop up on edge hover in full-screen presentation apps.
        try equal(backend.domain["autohide-time-modifier"] as? Double, 1.0, "keeps the delay multiplier at 1")
        try check((backend.domain["autohide-time-modifier"] as? Double ?? 0) > 0, "must not zero the fullscreen reveal wait")
        try check(backend.commands.contains { $0 == ["/usr/bin/defaults", "write", "com.apple.dock", "autohide-delay", "-float", "1000.0"] }, "writes expected delay")
        try check(backend.commands.contains { $0 == ["/usr/bin/defaults", "write", "com.apple.dock", "autohide-time-modifier", "-float", "1.0"] }, "writes normal time modifier")
        try equal(backend.commandCounts["killall"], 1)

        try check(engine.setEnabled(false) == nil, "disable succeeds")
        try equal(engine.enabled, false)
        try check(!engine.hasPendingBackup, "backup removed after restore")
        try equal(backend.domain["autohide"] as? Bool, false)
        try equal(backend.domain["autohide-delay"] as? Double, 0.5)
        try check(backend.domain["autohide-time-modifier"] == nil, "originally absent key removed")
        try equal(backend.commandCounts["killall"], 2, "Dock restarted on enable and restore")
    }),

    ("deepHide.corruptOrUnreadableBackupBlocksEnableWithoutOverwriting", {
        let garbage = Data("not-json".utf8)
        for (label, file) in [("corrupt", FakeDeepDockBackend.BackupFile.data(garbage)), ("unreadable", .unreadable)] {
            let backend = FakeDeepDockBackend()
            backend.domain = ["autohide": true]
            backend.backupFile = file
            let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
            let error = engine.setEnabled(true)
            try check(error != nil, "\(label): enable must fail")
            try check(error?.contains("enabling Deep Hide was cancelled") == true, "\(label): error explains refusal: \(error ?? "")")
            try equal(engine.enabled, false, "\(label): stays disabled")
            try check(backend.commands.isEmpty, "\(label): no preferences or Dock commands run")
            switch (file, backend.backupFile) {
            case (.data(let expected), .data(let actual)):
                try equal(actual, expected, "\(label): original backup bytes untouched")
            case (.unreadable, .unreadable):
                break
            default:
                throw TestFailure(description: "\(label): backup file changed")
            }
        }
    }),

    ("deepHide.enableBackupWriteFailureTouchesNoPreferences", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false]
        backend.failWriteBackup = true
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        let error = engine.setEnabled(true)
        try check(error?.contains("Failed to write the deep-hide backup") == true, "error: \(error ?? "")")
        try equal(engine.enabled, false)
        try check(!engine.hasPendingBackup, "no backup left behind")
        try check(backend.commands.isEmpty, "no defaults or killall command runs")
        try equal(backend.domain["autohide"] as? Bool, false, "domain untouched")
    }),

    ("deepHide.writeFailureRollsBackAndRemovesBackup", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false]
        backend.failingCommands = ["write:autohide-delay": (1, "write failed")]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        let error = engine.setEnabled(true)
        try check(error?.contains("autohide-delay") == true, "names failing key: \(error ?? "")")
        try check(error?.contains("were rolled back") == true, "reports successful rollback: \(error ?? "")")
        try equal(engine.enabled, false)
        try equal(backend.domain["autohide"] as? Bool, false, "original value written back")
        try check(backend.domain["autohide-delay"] == nil, "originally absent key restored to absent")
        try check(backend.domain["autohide-time-modifier"] == nil, "originally absent key restored to absent")
        try check(!engine.hasPendingBackup, "backup removed after full rollback")
    }),

    ("deepHide.rollbackFailureKeepsBackupAndReportsBoth", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false, "autohide-delay": 0.5]
        backend.failingCommands = [
            "write:autohide-time-modifier": (1, "third write failed"),
            "write:autohide": (1, "permission denied")
        ]
        // autohide is written twice: once to enable (succeeds), once to restore (fails).
        backend.failOnOccurrence = ["write:autohide": [2]]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        let error = engine.setEnabled(true)
        try check(error?.contains("Failed to write system Dock preference autohide-time-modifier") == true, "reports enabling failure: \(error ?? "")")
        try check(error?.contains("Rollback failed") == true, "reports rollback failure: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept: \(error ?? "")")
        try equal(engine.enabled, false)
        try check(engine.hasPendingBackup, "backup kept")
        guard case .data = backend.backupFile else {
            throw TestFailure(description: "backup must remain on disk")
        }
    }),

    ("deepHide.restoreFailureKeepsBackupAndStaysEnabledForRetry", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        try check(engine.setEnabled(true) == nil, "enable succeeds before fault injection")
        backend.failingCommands = ["write:autohide": (1, "permission denied")]
        let error = engine.setEnabled(false)
        try check(error?.contains("autohide") == true, "names failing key: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept: \(error ?? "")")
        try equal(engine.enabled, true, "stays enabled so the caller retries")
        try check(engine.hasPendingBackup, "pending backup remains")
        try equal(backend.commandCounts["killall"], 1, "no Dock restart after failed restore")
        try equal(backend.domain["autohide"] as? Bool, true, "hidden preference not restored")
    }),

    ("deepHide.missingKeyDeleteToleratedOnlyForDoesNotExist", {
        let backup = Data("{}".utf8)

        let tolerant = FakeDeepDockBackend()
        tolerant.backupFile = .data(backup)
        let tolerantEngine = DeepDockHiderEngine(dependencies: tolerant.makeDependencies())
        try check(tolerantEngine.setEnabled(false) == nil, "absent keys tolerated")
        try equal(tolerantEngine.enabled, false)
        try check(!tolerantEngine.hasPendingBackup, "backup removed")
        try equal(tolerant.commandCounts["killall"], 1)
        try equal(tolerant.commandCounts["delete:autohide"], 1, "delete still attempted once")

        let denied = FakeDeepDockBackend()
        denied.backupFile = .data(backup)
        denied.failingCommands = ["delete:autohide": (1, "Permission denied")]
        let deniedEngine = DeepDockHiderEngine(dependencies: denied.makeDependencies())
        let error = deniedEngine.setEnabled(false)
        try check(error?.contains("autohide") == true, "non-absent delete failure surfaces: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept")
        try check(deniedEngine.hasPendingBackup, "backup kept on delete failure")
        try check(denied.commandCounts["killall"] == nil, "Dock not restarted")
    }),

    ("deepHide.invalidBackupOnRestoreKeepsFileAndTouchesNothing", {
        let backend = FakeDeepDockBackend()
        let garbage = Data("not-json".utf8)
        backend.backupFile = .data(garbage)
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())

        let error = engine.setEnabled(false)
        try check(error?.contains("The backup file is corrupt") == true, "error: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept")
        try check(backend.commands.isEmpty, "no commands executed")
        try equal(engine.enabled, false)
        try check(engine.hasPendingBackup, "corrupt backup still present")

        let restoreError = engine.restoreIfNeeded()
        try check(restoreError?.contains("Could not read the deep-hide backup") == true, "restoreIfNeeded error: \(restoreError ?? "")")
        try check(backend.commands.isEmpty, "restoreIfNeeded touches nothing")
        guard case .data(let data) = backend.backupFile else {
            throw TestFailure(description: "corrupt backup deleted")
        }
        try equal(data, garbage)
    }),

    ("deepHide.removeBackupFailureReportedAndRetried", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        try check(engine.setEnabled(true) == nil, "enable succeeds before injected removal failure")
        backend.failRemoveBackup = true
        let error = engine.setEnabled(false)
        try check(error?.contains("deleting the backup file failed") == true, "error: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept")
        try equal(engine.enabled, true, "not fully restored until backup is retired")
        try check(engine.hasPendingBackup, "pending backup retained until removal succeeds")
        try equal(backend.domain["autohide"] as? Bool, false, "preferences were written back before removal failure")

        backend.failRemoveBackup = false
        try check(engine.setEnabled(false) == nil, "retry succeeds")
        try equal(engine.enabled, false)
        try check(!engine.hasPendingBackup, "backup finally removed")
    }),

    ("deepHide.restartFailureOnEnableRollsBack", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false]
        backend.failingCommands = ["killall": (1, "no such process")]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        let error = engine.setEnabled(true)
        try check(error?.contains("Failed to restart the system Dock") == true, "error: \(error ?? "")")
        try check(error?.contains("Rollback failed") == true, "rollback also needs killall and reports failure: \(error ?? "")")
        try check(error?.contains("the backup was kept") == true, "states backup kept")
        try equal(engine.enabled, false)
        try check(engine.hasPendingBackup, "preferences were written back but Dock restart failed, backup retained")
        try equal(backend.domain["autohide"] as? Bool, false, "original value written back")
    }),

    ("deepHide.existingValidBackupIsReusedNotOverwritten", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": true]
        let original = DeepDockHiderEngine.Backup(autohide: false, autohideDelay: 0.25, autohideTimeModifier: 1.0)
        let data = try JSONEncoder().encode(original)
        backend.backupFile = .data(data)
        backend.failWriteBackup = true
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())

        try check(engine.setEnabled(true) == nil, "existing backup reused even if writing would fail")
        try equal(engine.enabled, true)
        try check(engine.setEnabled(false) == nil, "restores from reused backup")
        try equal(backend.domain["autohide"] as? Bool, false)
        try equal(backend.domain["autohide-delay"] as? Double, 0.25)
        try equal(backend.domain["autohide-time-modifier"] as? Double, 1.0)
        try check(!engine.hasPendingBackup, "backup gone")
    }),

    ("deepHide.applyPlannerCoversToggleTransitions", {
        try equal(DeepHideApplyPlanner.action(force: false, desired: true, lastApplied: nil, enabled: false, hasPendingBackup: false), .enable)
        try equal(DeepHideApplyPlanner.action(force: false, desired: true, lastApplied: true, enabled: true, hasPendingBackup: false), .none)
        try equal(DeepHideApplyPlanner.action(force: true, desired: true, lastApplied: true, enabled: true, hasPendingBackup: false), .enable)
        try equal(DeepHideApplyPlanner.action(force: false, desired: false, lastApplied: false, enabled: false, hasPendingBackup: false), .none)
        try equal(DeepHideApplyPlanner.action(force: false, desired: false, lastApplied: true, enabled: false, hasPendingBackup: false), .disable)
        try equal(DeepHideApplyPlanner.action(force: false, desired: false, lastApplied: false, enabled: true, hasPendingBackup: false), .disable)
        try equal(DeepHideApplyPlanner.action(force: false, desired: false, lastApplied: false, enabled: false, hasPendingBackup: true), .disable, "pending backup must trigger restore even when toggle was already off")
        try equal(DeepHideApplyPlanner.action(force: true, desired: false, lastApplied: false, enabled: false, hasPendingBackup: false), .disable)
    }),

    ("deepHide.toggleOffAfterFailedEnableStillRestoresBackup", {
        let backend = FakeDeepDockBackend()
        backend.domain = ["autohide": false, "autohide-delay": 0.5]
        backend.failingCommands = [
            "write:autohide-time-modifier": (1, "third write failed"),
            "write:autohide": (1, "permission denied")
        ]
        backend.failOnOccurrence = ["write:autohide": [2]]
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        var lastApplied: Bool?

        let enableAction = DeepHideApplyPlanner.action(
            force: false,
            desired: true,
            lastApplied: lastApplied,
            enabled: engine.enabled,
            hasPendingBackup: engine.hasPendingBackup
        )
        try equal(enableAction, .enable)
        if let error = engine.setEnabled(true) {
            _ = error
            lastApplied = false
        } else {
            lastApplied = true
        }
        try equal(lastApplied, false, "failed enable is not recorded as applied")
        try check(engine.hasPendingBackup, "failed enable + failed rollback keeps the backup")
        try equal(engine.enabled, false)

        // The user now turns the toggle off. Recovery must be attempted immediately.
        backend.failingCommands = [:]
        backend.failOnOccurrence = [:]
        let disableAction = DeepHideApplyPlanner.action(
            force: false,
            desired: false,
            lastApplied: lastApplied,
            enabled: engine.enabled,
            hasPendingBackup: engine.hasPendingBackup
        )
        try equal(disableAction, .disable, "turning the toggle off retries the pending restore")
        if let error = engine.setEnabled(false) {
            _ = error
            lastApplied = true
        } else {
            lastApplied = false
        }
        try equal(lastApplied, false)
        try equal(engine.enabled, false)
        try check(!engine.hasPendingBackup, "backup removed after the retry succeeds")
        try equal(backend.domain["autohide"] as? Bool, false)
        try equal(backend.domain["autohide-delay"] as? Double, 0.5)
        try check(backend.domain["autohide-time-modifier"] == nil, "originally absent modifier restored to absent")
    }),

    ("deepHide.restoreIfNeededIsNoOpWithoutBackup", {
        let backend = FakeDeepDockBackend()
        let engine = DeepDockHiderEngine(dependencies: backend.makeDependencies())
        try check(engine.restoreIfNeeded() == nil, "nothing to restore")
        try equal(engine.enabled, false)
        try check(backend.commands.isEmpty, "no commands run")
    }),
]

let windowAndLocalizationTests: [(String, () throws -> Void)] = [

    // MARK: Window avoidance (AX-based desktop space reservation)

    ("config.windowAvoidanceDefaultsOnForLegacyConfigsAndPersistsFalse", {
        let dir = tempDirectory("avoidance-config")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        let legacy = """
        {
          "schemaVersion": 1,
          "settings": {"hotkey": {"enabled": true, "keyCode": 49, "modifiers": 6144}},
          "library": {"apps": {}, "folders": {}, "pages": [[]]},
          "displays": {}
        }
        """
        try legacy.write(to: store.configURL, atomically: true, encoding: .utf8)
        let loaded = store.load()
        try equal(loaded.settings.windowAvoidanceEnabled, true, "legacy config defaults window avoidance on")
        var doc = loaded
        doc.settings.windowAvoidanceEnabled = false
        try store.save(doc)
        try equal(store.load().settings.windowAvoidanceEnabled, false, "disabled flag persists")
    }),

    ("config.showBackgroundAppsDefaultsOnForLegacyConfigsAndPersistsFalse", {
        let dir = tempDirectory("background-apps-config")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        let legacy = """
        {
          "schemaVersion": 1,
          "settings": {"language": "en"},
          "library": {"apps": {}, "folders": {}, "pages": [[]]},
          "displays": {}
        }
        """
        try legacy.write(to: store.configURL, atomically: true, encoding: .utf8)
        let loaded = store.load()
        try equal(loaded.settings.showBackgroundApps, true, "legacy config defaults background apps on")
        var doc = loaded
        doc.settings.showBackgroundApps = false
        try store.save(doc)
        try equal(store.load().settings.showBackgroundApps, false, "disabled flag persists")
        try equal(GlobalSettings().showBackgroundApps, true, "fresh settings default background apps on")
    }),

    ("config.nativeDockImportOfferedDefaultsFalseForFreshAndTrueForLegacy", {
        try equal(GlobalSettings().nativeDockImportOffered, false, "fresh settings still need the first-run offer")
        let dir = tempDirectory("native-dock-flag")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigStore(directory: dir)
        try equal(store.load().settings.nativeDockImportOffered, false, "a missing config file is a fresh first launch")

        let legacy = """
        {
          "schemaVersion": 1,
          "settings": {"language": "en"},
          "library": {"apps": {}, "folders": {}, "pages": [[]]},
          "displays": {}
        }
        """
        try legacy.write(to: store.configURL, atomically: true, encoding: .utf8)
        try equal(store.load().settings.nativeDockImportOffered, true, "legacy configs without the key are treated as already offered")

        let minimal = "{\"schemaVersion\": 1}"
        try minimal.write(to: store.configURL, atomically: true, encoding: .utf8)
        try equal(store.load().settings.nativeDockImportOffered, true, "an existing minimal document without settings is treated as already offered")

        let unanswered = """
        {
          "schemaVersion": 1,
          "settings": {"nativeDockImportOffered": false},
          "library": {"apps": {}, "folders": {}, "pages": [[]]},
          "displays": {}
        }
        """
        try unanswered.write(to: store.configURL, atomically: true, encoding: .utf8)
        try equal(store.load().settings.nativeDockImportOffered, false, "an explicit false keeps the offer pending after an interrupted first run")
        var doc = store.load()
        doc.settings.nativeDockImportOffered = true
        try store.save(doc)
        try equal(store.load().settings.nativeDockImportOffered, true, "answered flag persists as true")
    }),

    ("nativeDock.snapshotReadsPersistentAppsLayoutAndSkipsInvalidEntries", {
        let root = tempDirectory("native-dock-parse")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Fallback", bundleID: "com.example.fallback")
        let fallbackURL = root.appendingPathComponent("Fallback.app", isDirectory: true)

        let domain: [String: Any] = [
            "orientation": "bottom",
            "autohide": NSNumber(value: true),
            "persistent-apps": [
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": "com.apple.systempreferences",
                        "file-label": "System Settings",
                        "file-data": [
                            "_CFURLString": "file:///System/Applications/System%20Settings.app/",
                            "_CFURLStringType": 15
                        ]
                    ]
                ],
                ["tile-type": "spacer-tile"],
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": "com.tencent.qq",
                        "file-label": "QQ",
                        "file-data": ["_CFURLString": "file:///Applications/QQ.app/"]
                    ]
                ],
                // Duplicate bundle ID (a copied .app) keeps the first occurrence.
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": "com.tencent.qq",
                        "file-label": "QQ Copy",
                        "file-data": ["_CFURLString": "file:///Applications/QQ%202.app/"]
                    ]
                ],
                // Missing bundle-identifier falls back to Bundle(url:) of the .app.
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "file-label": "Fallback Label",
                        "file-data": ["_CFURLString": fallbackURL.absoluteString]
                    ]
                ],
                // Missing bundle id and unresolvable path -> skipped.
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "file-label": "Broken",
                        "file-data": ["_CFURLString": "file:///Applications/NoSuchApp.app/"]
                    ]
                ],
                ["tile-type": "file-tile"],
                "garbage",
                // Bundle ID without file-data still migrates, with an empty path.
                [
                    "tile-type": "file-tile",
                    "tile-data": ["bundle-identifier": "com.example.nopath"]
                ]
            ]
        ]

        let snapshot = NativeDockImporter.snapshot(fromDomain: domain)
        try equal(snapshot.edge, .bottom, "native orientation maps to the bottom edge")
        try equal(snapshot.autoHide, true, "NSNumber autohide parses as Bool")
        try equal(snapshot.appCount, 4, "duplicates, spacers and invalid entries are not counted as apps")
        try equal(snapshot.pinned.count, 5, "4 apps + 1 spacer")
        try equal(snapshot.pinned[0], .app(NativeDockPinnedApp(
            bundleID: "com.apple.systempreferences",
            name: "System Settings",
            path: "/System/Applications/System Settings.app"
        )), "percent-escaped file URL is decoded")
        try equal(snapshot.pinned[1], .separator, "spacer tiles are preserved in order")
        try equal(snapshot.pinned[2], .app(NativeDockPinnedApp(
            bundleID: "com.tencent.qq",
            name: "QQ",
            path: "/Applications/QQ.app"
        )))
        try equal(snapshot.pinned[3], .app(NativeDockPinnedApp(
            bundleID: "com.example.fallback",
            name: "Fallback Label",
            path: fallbackURL.path
        )), "missing bundle-identifier resolves from the bundle on disk")
        try equal(snapshot.pinned[4], .app(NativeDockPinnedApp(
            bundleID: "com.example.nopath",
            name: "com.example.nopath",
            path: ""
        )), "a missing path falls back to the bundle ID as its name")
    }),

    ("nativeDock.snapshotHandlesEmptyAndMalformedLayout", {
        let empty = NativeDockImporter.snapshot(fromDomain: [:])
        try equal(empty, NativeDockSnapshot(), "an empty domain yields an empty snapshot")
        try equal(empty.appCount, 0)

        let malformed = NativeDockImporter.snapshot(fromDomain: [
            "orientation": "diagonal",
            "autohide": "yes",
            "persistent-apps": "not-an-array"
        ])
        try equal(malformed.edge, nil, "unknown orientation is ignored")
        try equal(malformed.autoHide, nil, "non-boolean autohide is ignored")
        try equal(malformed.pinned, [], "non-array persistent-apps is ignored")

        let uppercase = NativeDockImporter.snapshot(fromDomain: ["orientation": "LEFT", "autohide": false])
        try equal(uppercase.edge, .left, "orientation matching is case-insensitive")
        try equal(uppercase.autoHide, false, "Bool autohide parses")
        let numeric = NativeDockImporter.snapshot(fromDomain: ["orientation": "right", "autohide": NSNumber(value: 0)])
        try equal(numeric.edge, .right)
        try equal(numeric.autoHide, false, "NSNumber autohide parses")
    }),

    ("nativeDock.snapshotAndMigrationSkipNativeSystemLauncher", {
        let domain: [String: Any] = [
            "orientation": "bottom",
            "persistent-apps": [
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": SystemApps.nativeLauncherBundleID,
                        "file-label": "App",
                        "file-data": ["_CFURLString": "file:///System/Applications/Apps.app/"]
                    ]
                ],
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": "com.tencent.qq",
                        "file-label": "QQ",
                        "file-data": ["_CFURLString": "file:///Applications/QQ.app/"]
                    ]
                ]
            ]
        ]
        let snapshot = NativeDockImporter.snapshot(fromDomain: domain)
        try equal(snapshot.appCount, 1, "the native launcher is not counted as an importable app")
        try equal(snapshot.pinned, [.app(NativeDockPinnedApp(
            bundleID: "com.tencent.qq",
            name: "QQ",
            path: "/Applications/QQ.app"
        ))], "the native launcher is skipped while other pinned apps remain")

        // Migration also skips it when handed a manually built snapshot.
        let dockID = UUID()
        var doc = ConfigDocument()
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(id: dockID, edge: .left, pinned: [.launcher])
        ])
        let manual = NativeDockSnapshot(pinned: [
            .app(NativeDockPinnedApp(bundleID: SystemApps.nativeLauncherBundleID, name: "App", path: "/System/Applications/Apps.app")),
            .app(NativeDockPinnedApp(bundleID: "com.example.a", name: "A", path: "/Applications/A.app"))
        ])
        let result = NativeDockMigration.apply(manual, to: &doc, displayUUID: "d", dockID: dockID, language: .english)
        try equal(result?.importedAppIDs, ["com.example.a"])
        try equal(result?.addedLibraryAppIDs, ["com.example.a"])
        try check(doc.library.apps[SystemApps.nativeLauncherBundleID] == nil, "the native launcher is not added to the library")
        try equal(doc.displays["d"]?.docks.first?.pinned, [.launcher, .app("com.example.a")])
    }),

    ("nativeDock.migrationAddsAppsKeepsExistingPinsAndSyncsLayout", {
        let root = tempDirectory("native-dock-apply")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "ImportedApp", bundleID: "com.example.imported")
        let importedURL = root.appendingPathComponent("ImportedApp.app", isDirectory: true)

        let dockID = UUID()
        let display = "display-main"
        var doc = ConfigDocument()
        doc.library.apps["com.example.existing"] = AppItem(
            bundleID: "com.example.existing",
            name: "Existing Custom Name",
            path: "/tmp/existing.app",
            isSystem: false,
            isMissing: true
        )
        doc.displays[display] = DisplayProfile(displayUUID: display, displayName: "Main", docks: [
            DockConfig(
                id: dockID,
                edge: .left,
                pinned: [.launcher],
                appearance: DockAppearance(),
                behavior: DockBehavior(autoHide: true)
            )
        ])

        let snapshot = NativeDockSnapshot(pinned: [
            .app(NativeDockPinnedApp(bundleID: "com.example.existing", name: "Native Existing", path: "/Applications/NativeExisting.app")),
            .separator,
            .app(NativeDockPinnedApp(bundleID: "com.example.imported", name: "Imported Label", path: importedURL.path)),
            .app(NativeDockPinnedApp(bundleID: "com.example.missing", name: "Missing Label", path: ""))
        ], edge: .bottom, autoHide: false)

        let result = NativeDockMigration.apply(
            snapshot,
            to: &doc,
            displayUUID: display,
            dockID: dockID,
            language: .english
        )
        try check(result != nil, "applying to an existing dock returns a result")
        try equal(result?.importedAppIDs ?? [], ["com.example.existing", "com.example.imported", "com.example.missing"], "apps keep native order")
        try equal(result?.addedLibraryAppIDs ?? [], ["com.example.imported", "com.example.missing"], "only missing apps are added to the library")
        try equal(result?.skippedDuplicateAppIDs ?? [], [], "fresh pins have no duplicates")
        try equal(result?.separatorCount, 1, "spacer import is reported")
        try equal(result?.appliedEdge, .bottom, "native position is synced")
        try equal(result?.appliedAutoHide, false, "native auto-hide is synced")

        let dock = doc.displays[display]?.docks.first
        try equal(dock?.edge, .bottom, "dock moves to the native edge")
        try equal(dock?.behavior.autoHide, false, "dock auto-hide follows the native setting")
        try equal(dock?.pinned, [.launcher, .app("com.example.existing"), .separator, .app("com.example.imported"), .app("com.example.missing")], "launcher stays first, native entries follow in order")

        try equal(doc.library.apps["com.example.existing"]?.name, "Existing Custom Name", "existing library metadata is not overwritten")
        try equal(doc.library.apps["com.example.existing"]?.path, "/tmp/existing.app", "existing library path is not overwritten")
        try equal(doc.library.apps["com.example.imported"]?.name, "ImportedApp", "new library app name resolves from the bundle")
        try equal(doc.library.apps["com.example.imported"]?.path, importedURL.path)
        try equal(doc.library.apps["com.example.imported"]?.isMissing, false, "existing bundle is not marked missing")
        try equal(doc.library.apps["com.example.missing"]?.name, "Missing Label", "missing bundle keeps the native label")
        try equal(doc.library.apps["com.example.missing"]?.isMissing, true, "unresolvable bundle is marked missing")

        doc = ConfigValidator.normalized(doc)
        try equal(doc.displays[display]?.docks.first?.pinned.count, 5, "normalization keeps every migrated pin because the library now has the apps")
        let pageApps = doc.library.pages.flatMap { $0 }.compactMap { node -> String? in
            if case .app(let id) = node { return id }
            return nil
        }
        try check(pageApps.contains("com.example.imported") && pageApps.contains("com.example.missing"), "newly added library apps are filed into the Launchpad pages")
    }),

    ("nativeDock.migrationSkipsDuplicatesAndOccupiedEdges", {
        let leftID = UUID()
        let bottomID = UUID()
        let display = "display-multi"
        var doc = ConfigDocument()
        doc.library.apps["com.example.a"] = AppItem(bundleID: "com.example.a", name: "A", path: "/Applications/A.app", isSystem: false, isMissing: false)
        doc.displays[display] = DisplayProfile(displayUUID: display, displayName: "Main", docks: [
            DockConfig(id: leftID, edge: .left, pinned: [.launcher]),
            DockConfig(id: bottomID, edge: .bottom, pinned: [.launcher, .app("com.example.a")], behavior: DockBehavior(autoHide: true))
        ])

        let snapshot = NativeDockSnapshot(pinned: [
            .app(NativeDockPinnedApp(bundleID: "com.example.a", name: "A", path: "/Applications/A.app")),
            .separator,
            .app(NativeDockPinnedApp(bundleID: "com.example.b", name: "B", path: "/Applications/B.app"))
        ], edge: .left, autoHide: false)

        let result = NativeDockMigration.apply(
            snapshot,
            to: &doc,
            displayUUID: display,
            dockID: bottomID,
            language: .english
        )
        try equal(result?.importedAppIDs ?? [], ["com.example.b"], "already pinned apps are not duplicated")
        try equal(result?.skippedDuplicateAppIDs ?? [], ["com.example.a"], "duplicate pin is reported")
        try equal(result?.appliedEdge, nil, "an edge occupied by another dock is not stolen")
        try equal(result?.appliedAutoHide, false, "auto-hide still syncs when the edge is occupied")
        let bottomDock = doc.displays[display]?.docks.first(where: { $0.id == bottomID })
        try equal(bottomDock?.edge, .bottom, "dock stays on its free edge")
        try equal(bottomDock?.behavior.autoHide, false)
        try equal(bottomDock?.pinned, [.launcher, .app("com.example.a"), .separator, .app("com.example.b")])

        let before = doc
        let missingDock = NativeDockMigration.apply(snapshot, to: &doc, displayUUID: "unknown", dockID: bottomID, language: .english)
        try check(missingDock == nil, "unknown display returns nil")
        let missingDisplay = NativeDockMigration.apply(snapshot, to: &doc, displayUUID: display, dockID: UUID(), language: .english)
        try check(missingDisplay == nil, "unknown dock returns nil")
        try equal(doc, before, "failed applies leave the document untouched")
    }),

    ("nativeDock.snapshotResolvesBookmarkWhenURLMissingOrStale", {
        let root = tempDirectory("native-dock-bookmark")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Moved App", bundleID: "com.example.moved")
        let appURL = root.appendingPathComponent("Moved App.app", isDirectory: true)
        let resolvedPath = try appURL.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? appURL.path
        let bookmark = try appURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        let bookmarkOnly: [String: Any] = [
            "persistent-apps": [[
                "tile-type": "file-tile",
                "tile-data": [
                    "bundle-identifier": "com.example.moved",
                    "file-label": "Moved App",
                    "book": bookmark
                ] as [String: Any]
            ]]
        ]
        let fromBookmark = NativeDockImporter.snapshot(fromDomain: bookmarkOnly)
        guard case .app(let bookmarkApp)? = fromBookmark.pinned.first else {
            throw TestFailure(description: "bookmark-only tile should produce an app")
        }
        try equal(bookmarkApp.path, resolvedPath, "bookmark supplies the path when the URL is missing")

        let staleURL: [String: Any] = [
            "persistent-apps": [[
                "tile-type": "file-tile",
                "tile-data": [
                    "bundle-identifier": "com.example.moved",
                    "file-label": "Moved App",
                    "file-data": ["_CFURLString": "file:///Applications/Deleted%20Old%20Place.app/"],
                    "book": bookmark
                ] as [String: Any]
            ]]
        ]
        let fromStale = NativeDockImporter.snapshot(fromDomain: staleURL)
        guard case .app(let resolvedApp)? = fromStale.pinned.first else {
            throw TestFailure(description: "stale-URL tile should produce an app")
        }
        try equal(resolvedApp.path, resolvedPath, "bookmark wins over a stale URL that no longer exists")

        let corrupt: [String: Any] = [
            "persistent-apps": [[
                "tile-type": "file-tile",
                "tile-data": [
                    "bundle-identifier": "com.example.moved",
                    "file-label": "Moved App",
                    "book": Data([0x01, 0x02, 0x03])
                ] as [String: Any]
            ]]
        ]
        let fromCorrupt = NativeDockImporter.snapshot(fromDomain: corrupt)
        guard case .app(let corruptApp)? = fromCorrupt.pinned.first else {
            throw TestFailure(description: "corrupt bookmark tile should still import by bundle ID")
        }
        try equal(corruptApp.path, "", "unreadable bookmark leaves the path empty")
    }),

    ("nativeDock.migrationHealsMissingLibraryEntryFromBundleOnDisk", {
        let root = tempDirectory("native-dock-heal")
        defer { try? FileManager.default.removeItem(at: root) }
        makeAppBundle(in: root, name: "Healed", bundleID: "com.example.healed")
        let appURL = root.appendingPathComponent("Healed.app", isDirectory: true)

        let dockID = UUID()
        var doc = ConfigDocument()
        doc.library.apps["com.example.healed"] = AppItem(
            bundleID: "com.example.healed",
            name: "Healed",
            path: "",
            isSystem: false,
            isMissing: true
        )
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(id: dockID, edge: .bottom, pinned: [.launcher])
        ])
        let snapshot = NativeDockSnapshot(pinned: [
            .app(NativeDockPinnedApp(bundleID: "com.example.healed", name: "Healed", path: appURL.path))
        ])
        let result = NativeDockMigration.apply(snapshot, to: &doc, displayUUID: "d", dockID: dockID, language: .english)
        try equal(result?.importedAppIDs, ["com.example.healed"])
        try equal(result?.addedLibraryAppIDs, [], "existing library entry is reused")
        try equal(doc.library.apps["com.example.healed"]?.isMissing, false, "missing entry heals from the valid bundle path")
        try equal(doc.library.apps["com.example.healed"]?.path, appURL.path)
        try equal(doc.library.apps["com.example.healed"]?.name, "Healed")
    }),

    ("nativeDock.migrationResolvesEmptyPathViaLaunchServices", {
        // Finder always exists on macOS and is resolvable by bundle ID even though it lives
        // outside the usual application folders, so it exercises the LaunchServices fallback
        // for an imported tile whose own path is empty.
        let dockID = UUID()
        var doc = ConfigDocument()
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(id: dockID, edge: .left, pinned: [.launcher])
        ])
        let snapshot = NativeDockSnapshot(pinned: [
            .app(NativeDockPinnedApp(bundleID: SystemApps.finderBundleID, name: "Finder", path: ""))
        ])
        let result = NativeDockMigration.apply(snapshot, to: &doc, displayUUID: "d", dockID: dockID, language: .english)
        try equal(result?.addedLibraryAppIDs, [SystemApps.finderBundleID])
        let imported = doc.library.apps[SystemApps.finderBundleID]
        try equal(imported?.isMissing, false, "LaunchServices resolves the installed app")
        try check(imported?.path.isEmpty == false, "resolved path is stored")
        try check(FileManager.default.fileExists(atPath: imported?.path ?? ""), "resolved path exists on disk")
    }),

    ("avoidance.bandBuilderUsesFarSideOfStripOnEveryEdge", {
        let primary = ScreenGeometry(uuid: "p", name: "P", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062), safeAreaTop: 38, isBuiltin: true, isPrimary: true, cgFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let bottomNative = NativeDockFootprint(edge: .bottom, thickness: 67, estimated: false, measuredVisible: true)
        let bottomLayout = DockLayoutCalculator.layout(screen: primary, edge: .bottom, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative)
        let bottomBand = SpaceReservationBuilder.band(edge: .bottom, layout: bottomLayout)
        try equal(bottomBand, ReservedBand(edge: .bottom, boundary: 151), "67 Dock + 8 gap + 76 strip")
        try equal(bottomBand.boundary, bottomLayout.stripFrame.maxY)

        let leftLayout = DockLayoutCalculator.layout(screen: primary, edge: .left, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative)
        try equal(SpaceReservationBuilder.band(edge: .left, layout: leftLayout), ReservedBand(edge: .left, boundary: 76))
        let rightLayout = DockLayoutCalculator.layout(screen: primary, edge: .right, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative)
        try equal(SpaceReservationBuilder.band(edge: .right, layout: rightLayout), ReservedBand(edge: .right, boundary: 1724))
        let topLayout = DockLayoutCalculator.layout(screen: primary, edge: .top, iconSize: 48, edgeMargin: 0, nativeFootprint: bottomNative)
        try equal(SpaceReservationBuilder.band(edge: .top, layout: topLayout), ReservedBand(edge: .top, boundary: 1053))
    }),

    ("avoidance.plannerBottomBandResizeMoveAndZoom", {
        let bands = [ReservedBand(edge: .bottom, boundary: 151)]
        let limits = WindowAvoidanceLimits()

        // Dragging the bottom edge down: height grows, top edge stays -> shrink back to the band top.
        let resized = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 90, width: 600, height: 461),
            bands: bands,
            limits: limits
        )
        try equal(resized, CGRect(x: 100, y: 151, width: 600, height: 400), "bottom-edge resize stops at the band top, keeping the top edge")

        // A resize that only changes the width still avoids a bottom band the frame overlaps
        // (e.g. a zoom that keeps the height of a low window).
        let widened = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 120, width: 700, height: 400),
            bands: bands,
            limits: limits
        )
        try equal(widened, CGRect(x: 100, y: 151, width: 700, height: 369), "width-only resize overlapping the bottom band is still pulled back")

        // Maximize / zoom: fills the screen -> bottom is clamped to the band top, top stays.
        let zoomed = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129),
            bands: bands,
            limits: limits
        )
        try equal(zoomed, CGRect(x: 0, y: 151, width: 1800, height: 978), "zoom keeps the top edge and shrinks to the band")

        // Compliant or within tolerance -> nil (no AX write).
        try check(WindowAvoidancePlanner.adjustedFrame(windowFrame: CGRect(x: 100, y: 151, width: 600, height: 400), bands: bands, limits: limits) == nil, "compliant frame untouched")
        try check(WindowAvoidancePlanner.adjustedFrame(windowFrame: CGRect(x: 100, y: 150.8, width: 600, height: 400.2), bands: bands, limits: limits) == nil, "sub-tolerance deviation ignored")
    }),

    ("avoidance.plannerTopLeftRightBands", {
        let limits = WindowAvoidanceLimits()
        let top = [ReservedBand(edge: .top, boundary: 900)]
        let topResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 500, width: 600, height: 450),
            bands: top,
            limits: limits
        )
        try equal(topResize, CGRect(x: 100, y: 500, width: 600, height: 400), "top band shrinks keeping the bottom edge")

        let left = [ReservedBand(edge: .left, boundary: 76)]
        let leftResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 20, y: 100, width: 600, height: 400),
            bands: left,
            limits: limits
        )
        try equal(leftResize, CGRect(x: 76, y: 100, width: 544, height: 400), "left band shrinks keeping the right edge")

        let right = [ReservedBand(edge: .right, boundary: 1724)]
        let rightResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 1200, y: 100, width: 600, height: 400),
            bands: right,
            limits: limits
        )
        try equal(rightResize, CGRect(x: 1200, y: 100, width: 524, height: 400), "right band shrinks keeping the left edge")

        // Multi-edge: bottom + left at once.
        let multi = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 20, y: 100, width: 600, height: 400),
            bands: [ReservedBand(edge: .bottom, boundary: 151), ReservedBand(edge: .left, boundary: 76)],
            limits: limits
        )
        try equal(multi, CGRect(x: 76, y: 151, width: 544, height: 349), "independent axes resolve together")
    }),

    ("avoidance.plannerSideBandsShrinkWidthWithinDisplay", {
        let limits = WindowAvoidanceLimits()
        let display = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let leftBands = [ReservedBand(edge: .left, boundary: 76)]
        let rightBands = [ReservedBand(edge: .right, boundary: 1724)]

        // Full-width window resized into a side band: it cannot be translated without pushing
        // the opposite edge off screen, so its width is shrunk to the remaining work area.
        let leftFullResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 100, width: 1800, height: 600),
            bands: leftBands,
            displayBounds: display,
            limits: limits
        )
        try equal(leftFullResize, CGRect(x: 76, y: 100, width: 1724, height: 600), "left band: full-width resize shrinks width instead of overflowing the right edge")

        // A window resized past the display's far edge is narrowed to fit instead of sticking out.
        let leftBoundaryOverflow = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 76, y: 100, width: 1800, height: 600),
            bands: leftBands,
            displayBounds: display,
            limits: limits
        )
        try equal(leftBoundaryOverflow, CGRect(x: 76, y: 100, width: 1724, height: 600), "left band: boundary-aligned overflow is narrowed to the opposite display edge")

        let rightFullResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 100, width: 1800, height: 600),
            bands: rightBands,
            displayBounds: display,
            limits: limits
        )
        try equal(rightFullResize, CGRect(x: 0, y: 100, width: 1724, height: 600), "right band: full-width resize shrinks width instead of overflowing the left edge")

        // Side display with negative AppKit origin (external display above the built-in one):
        // a full-width window on the left band is narrowed from 2560 to 2484, keeping the right edge.
        let external = CGRect(x: -437, y: 1169, width: 2560, height: 1440)
        let externalBands = [ReservedBand(edge: .left, boundary: -361)]
        let externalResize = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: -437, y: 1169, width: 2560, height: 1409),
            bands: externalBands,
            displayBounds: external,
            limits: limits
        )
        try equal(externalResize, CGRect(x: -361, y: 1169, width: 2484, height: 1409), "external display: full-width window shrinks from 2560 to 2484")
        let externalPartial = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: -361, y: 1169, width: 2560, height: 1409),
            bands: externalBands,
            displayBounds: external,
            limits: limits
        )
        try equal(externalPartial, CGRect(x: -361, y: 1169, width: 2484, height: 1409), "external display: width resized past the far edge is narrowed to 2484")

        // Windows that do not touch a band and stay inside the display are left untouched even
        // when the display has side bands.
        let untouched = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 100, width: 600, height: 600),
            bands: leftBands,
            displayBounds: display,
            limits: limits
        )
        try check(untouched == nil, "a compliant window on a side-band display is not resized")

        // A normal window crossing a display edge toward a neighbouring display must not be
        // snapped back: the display's far edge only constrains windows too large to fit.
        let topCrossMove = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 900, width: 600, height: 450),
            bands: [ReservedBand(edge: .bottom, boundary: 151)],
            displayBounds: display,
            limits: limits
        )
        try check(topCrossMove == nil, "bottom band: normal window past the top edge crosses to the next display freely")
        let rightCrossMove = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 1400, y: 100, width: 600, height: 600),
            bands: leftBands,
            displayBounds: display,
            limits: limits
        )
        try check(rightCrossMove == nil, "left band: normal window past the right edge is not pulled back")

        // A window too tall for the work area is still fitted inside the display.
        let tooTall = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 50, width: 1800, height: 1129),
            bands: [ReservedBand(edge: .bottom, boundary: 151)],
            displayBounds: display,
            limits: limits
        )
        try equal(tooTall, CGRect(x: 0, y: 151, width: 1800, height: 1018), "oversized height is clamped to the display top and the band")
    }),

    ("avoidance.plannerMinimumSizeAndOpposingBands", {
        let limits = WindowAvoidanceLimits(minWidth: 120, minHeight: 80)
        // Short window crossing the bottom band: cannot shrink to >= minHeight keeping top -> lift.
        let lift = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 130, width: 300, height: 60),
            bands: [ReservedBand(edge: .bottom, boundary: 151)],
            limits: limits
        )
        try equal(lift, CGRect(x: 100, y: 151, width: 300, height: 60), "too short to shrink: whole window lifted")

        let topPush = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 100, y: 850, width: 300, height: 120),
            bands: [ReservedBand(edge: .top, boundary: 900)],
            limits: limits
        )
        try equal(topPush, CGRect(x: 100, y: 780, width: 300, height: 120), "too short below top band: pushed down")

        let leftPush = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 60, y: 100, width: 40, height: 100),
            bands: [ReservedBand(edge: .left, boundary: 76)],
            limits: limits
        )
        try equal(leftPush, CGRect(x: 76, y: 100, width: 40, height: 100), "narrow window pushed right")

        let bands = [ReservedBand(edge: .bottom, boundary: 151), ReservedBand(edge: .top, boundary: 900)]
        let fit = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 0, width: 1800, height: 1129),
            bands: bands,
            limits: limits
        )
        try equal(fit, CGRect(x: 0, y: 151, width: 1800, height: 749), "both bands fit into the remaining interval")

        // Interval narrower than the minimum height: pin to the lower boundary deterministically, and a
        // second pass sees no further change (no oscillation / AX write loop).
        let narrowBands = [ReservedBand(edge: .bottom, boundary: 200), ReservedBand(edge: .top, boundary: 250)]
        let pinned = WindowAvoidancePlanner.adjustedFrame(
            windowFrame: CGRect(x: 0, y: 0, width: 600, height: 400),
            bands: narrowBands,
            limits: limits
        )
        try equal(pinned, CGRect(x: 0, y: 200, width: 600, height: 80), "minimum size wins over fitting; pinned to lower boundary")
        if let pinned {
            let secondPass = WindowAvoidancePlanner.adjustedFrame(windowFrame: pinned, bands: narrowBands, limits: limits)
            try check(secondPass == nil, "already-pinned impossible constraint must be stable")
        }
    }),

    ("avoidance.plannerDominantDisplayIndex", {
        let screens = [
            CGRect(x: 0, y: 0, width: 1800, height: 1169),
            CGRect(x: -437, y: 1169, width: 2560, height: 1440)
        ]
        try equal(WindowAvoidancePlanner.dominantDisplayIndex(for: CGRect(x: 100, y: 100, width: 400, height: 300), displayFrames: screens), 0)
        try equal(WindowAvoidancePlanner.dominantDisplayIndex(for: CGRect(x: -200, y: 1400, width: 800, height: 600), displayFrames: screens), 1)
        // Straddling windows choose the display with the larger intersection.
        try equal(WindowAvoidancePlanner.dominantDisplayIndex(for: CGRect(x: 1500, y: 1000, width: 300, height: 250), displayFrames: screens), 0, "largest intersection wins: 169pt tall on primary vs 81pt on secondary")
        // Completely off every display: no dominant display.
        try equal(WindowAvoidancePlanner.dominantDisplayIndex(for: CGRect(x: -800, y: 300, width: 100, height: 100), displayFrames: screens), nil)
    }),

    ("avoidance.engineEmitsOnceTracksGesturesAndConfirms", {
        let engine = WindowAvoidanceEngine()
        let display = WindowAvoidanceDisplay(
            displayUUID: "p",
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062),
            bands: [ReservedBand(edge: .bottom, boundary: 151)]
        )
        engine.updateDisplays([display])

        let violating = WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: CGRect(x: 100, y: 90, width: 600, height: 461), isEligible: true)
        let first = engine.evaluate([violating], reason: "resized")
        try equal(first.count, 1)
        try equal(first[0].newFrame, CGRect(x: 100, y: 151, width: 600, height: 400))
        try equal(first[0].displayUUID, "p")
        try check(engine.hasPending(1), "adjustment pending confirmation")

        // Duplicate notifications with the same observed frame do not re-emit while in flight.
        try equal(engine.evaluate([violating], reason: "resized").count, 0)

        // Read-back equals target: confirmed, pending cleared, next evaluation is a no-op.
        engine.confirm(key: 1, actualFrame: CGRect(x: 100, y: 151, width: 600, height: 400))
        try check(!engine.hasPending(1) && !engine.isRejected(1), "confirmed cleanly")
        try equal(engine.evaluate([WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: CGRect(x: 100, y: 151, width: 600, height: 400), isEligible: true)], reason: "resized").count, 0)
        // Pure move after compliant baseline while the user is dragging into the band: parked.
        let movedState = WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true, isUserDragging: true)
        let moved = engine.evaluate([movedState], reason: "moved")
        try equal(moved.count, 0, "pure move into the band is not adjusted")
        // A later scan (no drag flag) with the same size keeps the window parked.
        let parkedRescan = WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true)
        try equal(engine.evaluate([parkedRescan], reason: "timer").count, 0, "parked window stays put on rescans")

        // A real size change on that parked window clears the placement exemption and the band
        // is enforced again on both axes — even when only the width changed.
        let widthResized = WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: CGRect(x: 100, y: 120, width: 700, height: 400), isEligible: true)
        let resizedAdjustment = engine.evaluate([widthResized], reason: "resized")
        try equal(resizedAdjustment.count, 1)
        try equal(resizedAdjustment[0].newFrame, CGRect(x: 100, y: 151, width: 700, height: 369), "width-only resize of a parked window is still pulled back to the band top")

        // Ineligible windows are ignored and their state forgotten.
        engine.confirm(key: 1, actualFrame: resizedAdjustment[0].newFrame)
        try equal(engine.evaluate([WindowAvoidanceWindowState(key: 1, pid: 42, bundleID: "com.example.app", frame: widthResized.frame, isEligible: false)], reason: "minimized").count, 0)
        try check(!engine.hasPending(1), "ineligible window dropped")

        // No bands (e.g., fullscreen Space) means no adjustment.
        engine.updateDisplays([])
        try equal(engine.evaluate([WindowAvoidanceWindowState(key: 2, pid: 7, bundleID: "com.other", frame: CGRect(x: 0, y: 0, width: 1800, height: 1129), isEligible: true)], reason: "fullscreen").count, 0)
    }),

    ("avoidance.engineRejectedCorrectionBacksOffAndRetriesOnChange", {
        let engine = WindowAvoidanceEngine()
        let display = WindowAvoidanceDisplay(
            displayUUID: "p",
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062),
            bands: [ReservedBand(edge: .bottom, boundary: 151)]
        )
        engine.updateDisplays([display])

        let frame = CGRect(x: 100, y: 90, width: 600, height: 461)
        let state = WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: frame, isEligible: true)
        let first = engine.evaluate([state], reason: "resized")
        try equal(first.count, 1)
        // App refused (read-back identical to before): mark rejected and stop fighting the same frame.
        engine.confirm(key: 10, actualFrame: frame)
        try check(engine.isRejected(10), "unchanged read-back marks rejection")
        try equal(engine.evaluate([state], reason: "resized").count, 0, "rejected frame not re-emitted")
        let retriedSmall = engine.evaluate([WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: CGRect(x: 100, y: 95, width: 600, height: 456), isEligible: true)], reason: "resized")
        try equal(retriedSmall.count, 1, "a genuinely different frame clears the rejection and is corrected again")
        try equal(retriedSmall[0].newFrame, CGRect(x: 100, y: 151, width: 600, height: 400))
        engine.confirm(key: 10, actualFrame: retriedSmall[0].newFrame)

        // Another resize from the compliant frame is corrected too.
        let changed = WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: CGRect(x: 100, y: 60, width: 600, height: 491), isEligible: true)
        let retried = engine.evaluate([changed], reason: "resized")
        try equal(retried.count, 1, "changed frame triggers a new correction")
        try equal(retried[0].newFrame, CGRect(x: 100, y: 151, width: 600, height: 400))

        // Partial read-back (size applied, origin not yet): never re-plan from the intermediate
        // frame, because compounding the correction would shrink the window a second time.
        engine.confirm(key: 10, actualFrame: CGRect(x: 100, y: 120, width: 600, height: 431))
        try check(engine.isRejected(10), "partial read-back is rejected rather than re-planned")
        let partialState = WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: CGRect(x: 100, y: 120, width: 600, height: 431), isEligible: true)
        try equal(engine.evaluate([partialState], reason: "readback_retry").count, 0, "intermediate frame does not emit a compounding correction")
        let newGesture = WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: CGRect(x: 100, y: 118, width: 600, height: 429), isEligible: true)
        let afterNewGesture = engine.evaluate([newGesture], reason: "resized")
        try equal(afterNewGesture.count, 1, "a genuinely new frame clears the rejection and retries")
        try equal(afterNewGesture[0].newFrame, CGRect(x: 100, y: 151, width: 600, height: 396), "a genuinely new resize shrinks from its own observed frame")
        engine.confirm(key: 10, actualFrame: afterNewGesture[0].newFrame)
        try check(!engine.isRejected(10), "converged after retry")
        try equal(engine.evaluate([WindowAvoidanceWindowState(key: 10, pid: 9, bundleID: "com.slow", frame: afterNewGesture[0].newFrame, isEligible: true)], reason: "resized").count, 0)

        // Reservation changes clear rejection bookkeeping and retry the same frame (a window
        // that was never dragged is still kept out of the band when the reservation changes).
        let engine2 = WindowAvoidanceEngine()
        engine2.updateDisplays([display])
        let s = WindowAvoidanceWindowState(key: 11, pid: 8, bundleID: "com.other", frame: frame, isEligible: true)
        try equal(engine2.evaluate([s], reason: "resized").count, 1)
        engine2.confirm(key: 11, actualFrame: frame)
        try check(engine2.isRejected(11), "refused frame is rejected")
        engine2.updateDisplays([display])
        try check(!engine2.isRejected(11), "display refresh clears rejection")
        try equal(engine2.evaluate([s], reason: "bands_changed").count, 1)
    }),

    ("avoidance.engineSideBandConstrainsWidthAndRejectsPartialReadback", {
        let engine = WindowAvoidanceEngine()
        let displayFrame = CGRect(x: -437, y: 1169, width: 2560, height: 1440)
        let display = WindowAvoidanceDisplay(
            displayUUID: "hp",
            frame: displayFrame,
            visibleFrame: displayFrame,
            bands: [ReservedBand(edge: .left, boundary: -361)]
        )
        engine.updateDisplays([display])

        let wide = WindowAvoidanceWindowState(
            key: 21, pid: 9, bundleID: "com.example.wide",
            frame: CGRect(x: -437, y: 1169, width: 2560, height: 1409),
            isEligible: true
        )
        let first = engine.evaluate([wide], reason: "bands_changed")
        try equal(first.count, 1)
        try equal(first[0].newFrame, CGRect(x: -361, y: 1169, width: 2484, height: 1409), "left band: width shrinks 2560 -> 2484 instead of pushing the window off the right edge")
        try check(engine.hasPending(21), "write is in flight")
        try check(engine.isPending(key: 21, target: first[0].newFrame), "in-flight target is tracked")

        // Notifications from the intermediate frame (only the origin applied) must not be planned.
        let partialState = WindowAvoidanceWindowState(
            key: 21, pid: 9, bundleID: "com.example.wide",
            frame: CGRect(x: -361, y: 1169, width: 2560, height: 1409),
            isEligible: true
        )
        try equal(engine.evaluate([partialState], reason: "moved").count, 0, "pending write blocks intermediate frames")

        // If the settled frame is still partial, reject it instead of shrinking again.
        engine.confirm(key: 21, actualFrame: partialState.frame)
        try check(engine.isRejected(21), "partial read-back is rejected rather than compounded")
        try equal(engine.evaluate([partialState], reason: "timer").count, 0, "unchanged partial frame is not adjusted again")

        // When the window settles back to its original full-width frame, retry still narrows it
        // to 2484 (never the old translate-only 2560 target). This same-size jump does not come
        // from a compliant frame, so it is NOT mistaken for a user placement.
        let retried = engine.evaluate([wide], reason: "timer")
        try equal(retried.count, 1, "a new frame clears the rejection")
        try equal(retried[0].newFrame, CGRect(x: -361, y: 1169, width: 2484, height: 1409), "retry keeps the width correction even when the frame was moved")
        engine.confirm(key: 21, actualFrame: retried[0].newFrame)
        try check(!engine.isRejected(21), "converged cleanly")

        // A delayed settle callback from a superseded correction must not confirm or retry the
        // replacement correction created after a reservation change.
        let beforeChange = engine.evaluate([wide], reason: "bands_changed")
        try equal(beforeChange.count, 1)
        let changedBand = WindowAvoidanceDisplay(
            displayUUID: "hp",
            frame: displayFrame,
            visibleFrame: displayFrame,
            bands: [ReservedBand(edge: .left, boundary: -355)]
        )
        engine.updateDisplays([changedBand])
        let replacement = engine.evaluate([wide], reason: "bands_changed")
        try equal(replacement.count, 1)
        try equal(replacement[0].newFrame, CGRect(x: -355, y: 1169, width: 2478, height: 1409))
        try check(!engine.isPending(key: 21, target: beforeChange[0].newFrame), "stale target no longer matches the in-flight correction")
        try check(engine.isPending(key: 21, target: replacement[0].newFrame), "replacement target is pending")
        engine.confirm(key: 21, actualFrame: replacement[0].newFrame)
        try check(!engine.isPending(key: 21, target: replacement[0].newFrame), "replacement confirmed cleanly")
    }),

    ("avoidance.engineParkingNeedsDragAndClearsWhenCompliant", {
        let engine = WindowAvoidanceEngine()
        let display = WindowAvoidanceDisplay(
            displayUUID: "p",
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062),
            bands: [ReservedBand(edge: .bottom, boundary: 151)]
        )
        engine.updateDisplays([display])

        // A same-size move into the band without an active drag (an app repositioning its own
        // window) is not a user placement: it is still corrected.
        let base = WindowAvoidanceWindowState(key: 1, pid: 1, bundleID: "com.app", frame: CGRect(x: 100, y: 200, width: 600, height: 400), isEligible: true)
        try equal(engine.evaluate([base], reason: "start").count, 0)
        let appMoved = WindowAvoidanceWindowState(key: 1, pid: 1, bundleID: "com.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true)
        let appAdjusted = engine.evaluate([appMoved], reason: "moved")
        try equal(appAdjusted.count, 1, "a non-drag move into the band is corrected, not parked")
        try equal(appAdjusted[0].newFrame, CGRect(x: 100, y: 151, width: 600, height: 369), "the band shrinks the moved frame from the band side")
        engine.confirm(key: 1, actualFrame: appAdjusted[0].newFrame)

        // A real drag (isUserDragging from a live drag session) from a compliant frame into the
        // band parks the window.
        let start = WindowAvoidanceWindowState(key: 2, pid: 2, bundleID: "com.app", frame: CGRect(x: 100, y: 200, width: 600, height: 400), isEligible: true)
        try equal(engine.evaluate([start], reason: "start").count, 0)
        let draggedIn = WindowAvoidanceWindowState(key: 2, pid: 2, bundleID: "com.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true, isUserDragging: true)
        try equal(engine.evaluate([draggedIn], reason: "moved").count, 0, "a drag into the band is parked")
        let draggedInRescan = WindowAvoidanceWindowState(key: 2, pid: 2, bundleID: "com.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true)
        try equal(engine.evaluate([draggedInRescan], reason: "timer").count, 0, "a parked window stays put on rescans")

        // A window still parked inside the band keeps its exemption when the band grows.
        let stillIn = WindowAvoidanceWindowState(key: 3, pid: 3, bundleID: "com.app", frame: CGRect(x: 100, y: 120, width: 600, height: 400), isEligible: true, isUserDragging: true)
        try equal(engine.evaluate([WindowAvoidanceWindowState(key: 3, pid: 3, bundleID: "com.app", frame: CGRect(x: 100, y: 200, width: 600, height: 400), isEligible: true)], reason: "start").count, 0)
        try equal(engine.evaluate([stillIn], reason: "moved").count, 0, "third window parked inside the band")

        // Dragging the parked window back to a compliant spot clears the exemption...
        let draggedOut = WindowAvoidanceWindowState(key: 2, pid: 2, bundleID: "com.app", frame: CGRect(x: 100, y: 200, width: 600, height: 400), isEligible: true, isUserDragging: true)
        try equal(engine.evaluate([draggedOut], reason: "moved").count, 0)
        // ...so after the Dock gets thicker (band boundary 151 -> 251), that frame is now inside
        // the band and is corrected again, while the still-parked window stays put.
        var thickDisplay = display
        thickDisplay.bands = [ReservedBand(edge: .bottom, boundary: 251)]
        engine.updateDisplays([thickDisplay])
        let corrected = engine.evaluate([draggedOut], reason: "bands_changed")
        try equal(corrected.count, 1, "a window that had returned to a compliant spot is corrected after the band grows")
        try equal(corrected[0].newFrame, CGRect(x: 100, y: 251, width: 600, height: 349), "the grown band pulls it back to the new boundary")
        try equal(engine.evaluate([stillIn], reason: "timer").count, 0, "a window still parked inside the band keeps its spot")
    }),

    ("avoidance.dragSessionMatchesFreshSameAppPointerInWindow", {
        let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
        let inside = CGPoint(x: 400, y: 120)
        let fresh = WindowDragSession(pid: 42, pointerCG: inside, lastDragTime: 100)
        try check(fresh.isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "fresh session for the same app with pointer inside the window matches")
        try check(fresh.isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.8), "still valid at the end of the grace period (late AX callback or scan)")
        try check(!fresh.isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 101), "expired session no longer counts")
        try check(!fresh.isDragging(windowKey: 1, windowPid: 7, windowFrameCG: frame, now: 100.2), "another app's window does not match")
        try check(!WindowDragSession(pid: nil, pointerCG: inside, lastDragTime: 100).isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "missing app pid does not match")
        try check(!WindowDragSession(pid: 42, pointerCG: CGPoint(x: 10, y: 10), lastDragTime: 100).isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "pointer outside the window does not match")
        try check(WindowDragSession(pid: 42, pointerCG: CGPoint(x: 99, y: 99), lastDragTime: 100).isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "pointer within 2pt of the window frame still matches")
        try check(!WindowDragSession(pid: 42, pointerCG: inside, lastDragTime: 0).isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "no drag ever seen does not match")
        // Once the drag locks onto a window, an overlapping sibling of the same app stops matching.
        let locked = WindowDragSession(pid: 42, pointerCG: inside, lastDragTime: 100, lockedKey: 1)
        try check(locked.isDragging(windowKey: 1, windowPid: 42, windowFrameCG: frame, now: 100.2), "the locked drag window matches")
        try check(!locked.isDragging(windowKey: 2, windowPid: 42, windowFrameCG: frame, now: 100.2), "an overlapping sibling window of the same app does not match once locked")
    }),

    ("avoidance.engineRetainAndForgetPruneClosedWindows", {
        let engine = WindowAvoidanceEngine()
        let display = WindowAvoidanceDisplay(
            displayUUID: "p",
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062),
            bands: [ReservedBand(edge: .bottom, boundary: 151)]
        )
        engine.updateDisplays([display])
        let w1 = WindowAvoidanceWindowState(key: 1, pid: 1, bundleID: "a", frame: CGRect(x: 100, y: 90, width: 600, height: 461), isEligible: true)
        let w2 = WindowAvoidanceWindowState(key: 2, pid: 2, bundleID: "b", frame: CGRect(x: 100, y: 90, width: 600, height: 461), isEligible: true)
        try equal(engine.evaluate([w1, w2], reason: "start").count, 2)
        try check(engine.hasPending(1) && engine.hasPending(2), "both windows have in-flight adjustments")
        engine.retain(keys: [1])
        try check(engine.hasPending(1) && !engine.hasPending(2), "retain drops closed windows only")
        engine.forget(1)
        try check(!engine.hasPending(1), "forget drops the window")
    }),

    ("avoidance.engineUnreservedDisplayWinsForMostlyUnreservedWindow", {
        // Two screens side by side: A reserved (bottom band 151), B unreserved (e.g. fullscreen Space).
        let engine = WindowAvoidanceEngine()
        let screenA = WindowAvoidanceDisplay(
            displayUUID: "A",
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 67, width: 1800, height: 1062),
            bands: [ReservedBand(edge: .bottom, boundary: 151)]
        )
        let screenB = WindowAvoidanceDisplay(
            displayUUID: "B",
            frame: CGRect(x: 1800, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 1800, y: 0, width: 1800, height: 1129),
            bands: []
        )
        engine.updateDisplays([screenA, screenB])

        // Window mostly on B (unreserved) but a small part overlaps A; sits low on both.
        // Its dominant display is B (empty bands) -> must NOT be adjusted even though it overlaps A's band.
        let mostlyOnB = WindowAvoidanceWindowState(
            key: 20, pid: 5, bundleID: "com.example.b",
            frame: CGRect(x: 1600, y: 50, width: 800, height: 600),
            isEligible: true
        )
        try equal(engine.evaluate([mostlyOnB], reason: "resized").count, 0, "dominant unreserved display means no adjustment")

        // The same frame mostly on A must be adjusted.
        let mostlyOnA = WindowAvoidanceWindowState(
            key: 21, pid: 5, bundleID: "com.example.a",
            frame: CGRect(x: 1000, y: 50, width: 800, height: 600),
            isEligible: true
        )
        let adjusted = engine.evaluate([mostlyOnA], reason: "resized")
        try equal(adjusted.count, 1)
        try equal(adjusted[0].displayUUID, "A")
        try equal(adjusted[0].newFrame, CGRect(x: 1000, y: 151, width: 800, height: 499))
    }),

    // MARK: Localization

    ("localization.systemLanguageResolutionFollowsPreferredOrder", {
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .simplifiedChinese)
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["en-US", "zh-Hans-CN"]), .english)
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["zh-Hant-TW", "en-US"]), .simplifiedChinese, "all Chinese variants map to the shipped Simplified Chinese UI")
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["zh_CN"]), .simplifiedChinese, "legacy underscore tags are recognized")
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["ja-JP", "en-GB"]), .english, "unsupported first language falls through to the next preferred one")
        try equal(LanguagePreference.system.resolved(preferredLanguages: ["fr-FR"]), .english, "unsupported-only list falls back to English")
        try equal(LanguagePreference.system.resolved(preferredLanguages: []), .english)
        try equal(LanguagePreference.english.resolved(preferredLanguages: ["zh-Hans-CN"]), .english, "explicit English overrides a Chinese system")
        try equal(LanguagePreference.simplifiedChinese.resolved(preferredLanguages: ["en-US"]), .simplifiedChinese, "explicit Chinese overrides an English system")
        try equal(LanguagePreference.system.rawValue, "system")
        try equal(LanguagePreference.english.rawValue, "en")
        try equal(LanguagePreference.simplifiedChinese.rawValue, "zh-Hans")

        L10n.language = .english
        defer { L10n.language = .english }
        try equal(LanguagePreference.system.displayName, "System")
        try equal(LanguagePreference.english.displayName, "English")
        try equal(LanguagePreference.simplifiedChinese.displayName, "简体中文")
        L10n.language = .simplifiedChinese
        try equal(LanguagePreference.system.displayName, "跟随系统")
    }),

    ("localization.defaultFollowsSystemAndConfigPersistsLanguage", {
        L10n.language = .english
        defer { L10n.language = .english }
        try equal(ConfigDocument().settings.language, .system, "fresh config follows the system language")
        try equal(GlobalSettings().language, .system)

        let legacy = "{\"schemaVersion\": 1, \"settings\": {\"fullscreenMode\": \"auto\"}}"
        let legacyDoc = try JSONDecoder().decode(ConfigDocument.self, from: Data(legacy.utf8))
        try equal(legacyDoc.settings.language, .system, "legacy config without language follows the system")

        let unknown = "{\"schemaVersion\": 1, \"settings\": {\"language\": \"fr\"}}"
        let unknownDoc = try JSONDecoder().decode(ConfigDocument.self, from: Data(unknown.utf8))
        try equal(unknownDoc.settings.language, .system, "unknown language falls back to following the system")

        // Existing explicit values remain explicit overrides.
        let explicitEnglish = "{\"schemaVersion\": 1, \"settings\": {\"language\": \"en\"}}"
        try equal(try JSONDecoder().decode(ConfigDocument.self, from: Data(explicitEnglish.utf8)).settings.language, .english)
        let explicitChinese = "{\"schemaVersion\": 1, \"settings\": {\"language\": \"zh-Hans\"}}"
        try equal(try JSONDecoder().decode(ConfigDocument.self, from: Data(explicitChinese.utf8)).settings.language, .simplifiedChinese)

        let dir = tempDirectory("localization")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(directory: dir)
        var doc = ConfigDocument()
        doc.settings.language = .simplifiedChinese
        try store.save(doc)
        try equal(store.load().settings.language, .simplifiedChinese, "explicit language persists in config.json")
        let raw = try String(contentsOf: store.configURL, encoding: .utf8)
        try check(raw.contains("\"zh-Hans\""), "language value written to config.json")

        doc.settings.language = .system
        try store.save(doc)
        try equal(store.load().settings.language, .system, "system preference persists in config.json")
    }),

    ("localization.catalogCoversEveryKeyWithBothLanguagesAndMatchingPlaceholders", {
        L10n.language = .english
        defer { L10n.language = .english }
        let placeholderPattern = try NSRegularExpression(pattern: "\\{([0-9]+)\\}")
        func placeholders(_ text: String) -> [Int] {
            let ns = text as NSString
            return placeholderPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
                Int(ns.substring(with: $0.range(at: 1)))
            }
        }
        func containsCJK(_ text: String) -> Bool {
            text.unicodeScalars.contains { scalar in
                (0x3400...0x4DBF).contains(scalar.value)
                    || (0x4E00...0x9FFF).contains(scalar.value)
                    || (0xF900...0xFAFF).contains(scalar.value)
            }
        }
        try check(L10nKey.allCases.count >= 150, "catalog should cover the app's UI strings")
        for key in L10nKey.allCases {
            let en = L10n.template(key, in: .english)
            let zh = L10n.template(key, in: .simplifiedChinese)
            try check(!en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key): empty English template")
            try check(!zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key): empty Chinese template")
            try check(en != zh, "\(key): Chinese template accidentally equals English")
            try check(!containsCJK(en), "\(key): English template contains CJK: \(en)")
            let enSlots = placeholders(en)
            let zhSlots = placeholders(zh)
            try equal(enSlots, zhSlots, "\(key): placeholder mismatch en=\(en) zh=\(zh)")
            let slotCount = (enSlots.max() ?? -1) + 1
            try check(slotCount <= 2, "\(key): unexpected placeholder count \(slotCount)")
            if slotCount == 0 {
                try equal(L10n.t(key), en, "\(key): English lookup with no args")
            } else if slotCount == 1 {
                let out = L10n.t(key, "X")
                try check(!out.contains("{0}"), "\(key): unreplaced placeholder: \(out)")
            } else {
                let out = L10n.t(key, "X", "Y")
                try check(!out.contains("{0}") && !out.contains("{1}"), "\(key): unreplaced placeholder: \(out)")
            }
        }
    }),

    ("localization.switchingLanguageLocalizesCoreStrings", {
        L10n.language = .english
        defer { L10n.language = .english }

        try equal(Edge.left.displayName, "Left")
        try equal(Edge.bottom.displayName, "Bottom")
        try equal(FullscreenMode.edgeOnly.displayName, "Edge Trigger Only")
        try equal(ConfigStoreError.encodingFailed.errorDescription, "Failed to encode configuration")
        try equal(ConfigStoreError.replaceFailed("x").errorDescription, "Failed to save configuration: x")
        try equal(LaunchpadImportError.emptyLayout.errorDescription, "The legacy Launchpad database contains no importable pages")
        try equal(LaunchpadImportError.unreadable("bad").errorDescription, "Could not read the legacy Launchpad database: bad")
        try equal(L10n.t(.contextPinToTop), "Pin to Top")
        try equal(L10n.t(.contextUnpinTop), "Unpin from Top")

        var englishLibrary = AppLibrary.empty
        englishLibrary.apps["a"] = makeApp("a")
        englishLibrary.apps["b"] = makeApp("b")
        englishLibrary.pages = [[.app("a"), .app("b")]]
        guard let englishFolder = LibraryOps.combineApp(appID: "b", with: "a", in: &englishLibrary) else {
            throw TestFailure(description: "English folder not created")
        }
        try equal(englishLibrary.folders[englishFolder]?.name, "Folder 1")

        L10n.language = .simplifiedChinese
        try equal(Edge.left.displayName, "左边")
        try equal(FullscreenMode.edgeOnly.displayName, "始终只留触发边")
        try equal(ConfigStoreError.encodingFailed.errorDescription, "配置编码失败")
        try equal(ConfigStoreError.replaceFailed("x").errorDescription, "配置写入失败：x")
        try equal(LaunchpadImportError.emptyLayout.errorDescription, "旧 Launchpad 数据库里没有可导入的页面")
        try equal(LaunchpadImportError.unreadable("bad").errorDescription, "无法读取旧 Launchpad 数据库：bad")
        try equal(L10n.t(.contextPinToTop), "置顶")
        try equal(L10n.t(.contextUnpinTop), "取消置顶")

        var chineseLibrary = AppLibrary.empty
        chineseLibrary.apps["a"] = makeApp("a")
        chineseLibrary.apps["b"] = makeApp("b")
        chineseLibrary.pages = [[.app("a"), .app("b")]]
        guard let chineseFolder = LibraryOps.combineApp(appID: "b", with: "a", in: &chineseLibrary) else {
            throw TestFailure(description: "Chinese folder not created")
        }
        try equal(chineseLibrary.folders[chineseFolder]?.name, "文件夹 1")

        let chineseBackend = FakeDeepDockBackend()
        chineseBackend.backupFile = .data(Data("not-json".utf8))
        let chineseEngine = DeepDockHiderEngine(dependencies: chineseBackend.makeDependencies())
        let chineseError = chineseEngine.setEnabled(true)
        try check(chineseError?.contains("已取消启用") == true, "Chinese engine error: \(chineseError ?? "")")

        L10n.language = .english
        let englishBackend = FakeDeepDockBackend()
        englishBackend.backupFile = .data(Data("not-json".utf8))
        let englishEngine = DeepDockHiderEngine(dependencies: englishBackend.makeDependencies())
        let englishError = englishEngine.setEnabled(true)
        try check(englishError?.contains("enabling Deep Hide was cancelled") == true, "English engine error: \(englishError ?? "")")
    }),
    ("folderIcons.catalogAndSanitize", {
        let colorIDs = FolderIconCatalog.colors.map(\.id)
        try equal(Set(colorIDs).count, colorIDs.count, "color ids unique")
        try check(colorIDs.contains(FolderIconCatalog.defaultColorID), "default color present")
        for option in FolderIconCatalog.colors {
            try equal(FolderIconCatalog.colorHex(option.id), option.hex, "hex lookup \(option.id)")
            let englishName = L10n.template(option.nameKey, in: .english)
            let chineseName = L10n.template(option.nameKey, in: .simplifiedChinese)
            try check(!englishName.isEmpty && !chineseName.isEmpty && englishName != chineseName, "localized color name \(option.id)")
        }
        try equal(Set(FolderIconCatalog.symbols).count, FolderIconCatalog.symbols.count, "symbols unique")
        try equal(Set(FolderIconCatalog.emojis).count, FolderIconCatalog.emojis.count, "emojis unique")
        try check(FolderIconCatalog.symbols.contains("star.fill"), "curated symbol present")
        try check(FolderIconCatalog.emojis.contains("⭐️"), "curated emoji present")
        try equal(FolderIconCatalog.colorHex("missing-color"), FolderIconCatalog.colorHex(FolderIconCatalog.defaultColorID), "unknown color id falls back")

        try equal(FolderIcon.symbol("star.fill", color: "purple").sanitized(), .symbol("star.fill", color: "purple"), "valid symbol kept")
        try equal(FolderIcon.symbol(" star.fill ", color: " purple ").sanitized(), .symbol("star.fill", color: "purple"), "symbol and color trimmed")
        try check(FolderIcon.symbol("definitely.not.a.symbol").sanitized() == nil, "unknown symbol rejected")
        try equal(FolderIcon.symbol("star.fill", color: "chartreuse").sanitized(), .symbol("star.fill", color: FolderIconCatalog.defaultColorID), "unknown color falls back to default")
        try equal(FolderIcon(kind: .symbol, value: "heart.fill", color: "").sanitized(), .symbol("heart.fill", color: FolderIconCatalog.defaultColorID), "empty color falls back")
        try equal(FolderIcon.emoji("  ⭐️  ").sanitized(), .emoji("⭐️"), "emoji trimmed and kept")
        try equal(FolderIcon.emoji("👨‍👩‍👧‍👦x").sanitized(), .emoji("👨‍👩‍👧‍👦"), "single grapheme cluster kept")
        try check(FolderIcon.emoji("   ").sanitized() == nil, "blank emoji rejected")
    }),
    ("library.renameAndSetFolderIcon", {
        var library = AppLibrary.empty
        library.apps["a"] = makeApp("a")
        library.apps["b"] = makeApp("b")
        let folderID = UUID()
        library.folders[folderID] = AppFolder(id: folderID, name: "Tools", appIDs: ["a", "b"])
        library.pages = [[.folder(folderID)]]

        try check(LibraryOps.renameFolder(folderID, to: "   Utilities  ", in: &library), "rename trims")
        try equal(library.folders[folderID]?.name, "Utilities")
        try check(!LibraryOps.renameFolder(folderID, to: "Utilities", in: &library), "same name is a no-op")
        try check(!LibraryOps.renameFolder(folderID, to: "   \n", in: &library), "blank name rejected")
        try equal(library.folders[folderID]?.name, "Utilities", "blank name keeps the old name")
        try check(!LibraryOps.renameFolder(UUID(), to: "Ghost", in: &library), "missing folder rejected")

        try check(LibraryOps.setFolderIcon(.symbol("star.fill", color: "purple"), for: folderID, in: &library), "icon set")
        try equal(library.folders[folderID]?.icon, .symbol("star.fill", color: "purple"))
        try check(!LibraryOps.setFolderIcon(.symbol("star.fill", color: "purple"), for: folderID, in: &library), "same icon is a no-op")
        try check(!LibraryOps.setFolderIcon(.symbol("not.a.symbol", color: "blue"), for: folderID, in: &library), "unrenderable icon rejected")
        try equal(library.folders[folderID]?.icon, .symbol("star.fill", color: "purple"), "rejected icon leaves the old icon")
        try check(LibraryOps.setFolderIcon(.emoji("🚀"), for: folderID, in: &library), "emoji icon set")
        try equal(library.folders[folderID]?.icon, .emoji("🚀"))
        try check(LibraryOps.setFolderIcon(nil, for: folderID, in: &library), "reset to default")
        try check(library.folders[folderID]?.icon == nil, "default icon is nil")
        try check(!LibraryOps.setFolderIcon(nil, for: folderID, in: &library), "reset again is a no-op")
        try check(!LibraryOps.setFolderIcon(.emoji("🚀"), for: UUID(), in: &library), "missing folder rejected")

        library.folders[folderID]?.icon = FolderIcon(kind: .symbol, value: "not.a.symbol", color: "blue")
        LibraryOps.normalize(&library)
        try check(library.folders[folderID]?.icon == nil, "normalize drops unrenderable icon")
        library.folders[folderID]?.icon = FolderIcon(kind: .symbol, value: "star.fill", color: "nope")
        LibraryOps.normalize(&library)
        try equal(library.folders[folderID]?.icon, .symbol("star.fill", color: FolderIconCatalog.defaultColorID), "normalize repairs unknown color")
    }),
    ("config.folderIconPersistsAndDecodesLegacy", {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let symbolFolderID = UUID()
        let emojiFolderID = UUID()
        var library = AppLibrary.empty
        library.apps["a"] = makeApp("a")
        library.apps["b"] = makeApp("b")
        library.folders[symbolFolderID] = AppFolder(
            id: symbolFolderID,
            name: "Tools",
            appIDs: ["a"],
            icon: .symbol("wrench.and.screwdriver.fill", color: "teal")
        )
        library.folders[emojiFolderID] = AppFolder(id: emojiFolderID, name: "Play", appIDs: ["b"], icon: .emoji("🎮"))
        library.pages = [[.folder(symbolFolderID), .folder(emojiFolderID)]]
        let data = try encoder.encode(ConfigDocument(library: library))
        let decoded = try decoder.decode(ConfigDocument.self, from: data)
        try equal(decoded.library.folders[symbolFolderID]?.icon, .symbol("wrench.and.screwdriver.fill", color: "teal"), "symbol icon round-trips")
        try equal(decoded.library.folders[emojiFolderID]?.icon, .emoji("🎮"), "emoji icon round-trips")
        try equal(decoded.library.folders[symbolFolderID]?.appIDs, ["a"], "membership preserved")

        let legacy = "{\"id\":\"\(symbolFolderID.uuidString)\",\"name\":\"Legacy\",\"appIDs\":[\"a\"]}"
        let legacyFolder = try decoder.decode(AppFolder.self, from: Data(legacy.utf8))
        try equal(legacyFolder.name, "Legacy")
        try check(legacyFolder.icon == nil, "legacy folder decodes without a custom icon")

        let unknownSymbol = "{\"id\":\"\(emojiFolderID.uuidString)\",\"name\":\"Broken\",\"appIDs\":[\"b\"],\"icon\":{\"kind\":\"symbol\",\"value\":\"not.a.symbol\",\"color\":\"blue\"}}"
        let brokenFolder = try decoder.decode(AppFolder.self, from: Data(unknownSymbol.utf8))
        try check(brokenFolder.icon == nil, "unknown stored symbol falls back to the default preview")
        let corrupt = "{\"id\":\"\(emojiFolderID.uuidString)\",\"name\":\"Corrupt\",\"appIDs\":[\"b\"],\"icon\":\"oops\"}"
        let corruptFolder = try decoder.decode(AppFolder.self, from: Data(corrupt.utf8))
        try check(corruptFolder.icon == nil, "malformed icon payload does not fail folder decode")
    }),

    // MARK: Collapsed-strip magnification

    ("config.magnificationDefaultsOffClampsAndPersistsPerDock", {
        try equal(DockAppearance().magnification, 0, "new docks start with magnification off")
        try equal(DockAppearance.defaultMagnification, 0)
        try equal(DockAppearance.clampMagnification(-0.5), 0)
        try equal(DockAppearance.clampMagnification(2.5), 1)
        try equal(DockAppearance.clampMagnification(0.55), 0.55)
        try equal(DockAppearance.clampMagnification(.nan), 0)

        let legacy = "{\"iconSize\": 48, \"spacing\": 10}"
        let decodedLegacy = try JSONDecoder().decode(DockAppearance.self, from: Data(legacy.utf8))
        try equal(decodedLegacy.magnification, 0, "legacy appearance without magnification stays off")

        let clamped = DockAppearance(magnification: 99)
        try equal(clamped.magnification, 1)

        let custom = DockAppearance(iconSize: 52, spacing: 14, magnification: 0.6, showLabels: true)
        let roundTrip = try JSONDecoder().decode(DockAppearance.self, from: try JSONEncoder().encode(custom))
        try equal(roundTrip, custom, "magnification round-trips through JSON")

        var doc = ConfigDocument()
        doc.displays["d"] = DisplayProfile(displayUUID: "d", docks: [
            DockConfig(edge: .left, appearance: DockAppearance(magnification: 0.8)),
            DockConfig(edge: .right, appearance: DockAppearance(magnification: 0))
        ])
        let normalized = ConfigValidator.normalized(doc)
        let reloaded = try JSONDecoder().decode(ConfigDocument.self, from: try JSONEncoder().encode(normalized))
        try equal(reloaded.displays["d"]?.docks.map(\.appearance.magnification), [0.8, 0], "magnification is stored per dock")
    }),

    ("magnification.falloffAndStrengthProfile", {
        try equal(DockMagnification.clampStrength(-1), 0)
        try equal(DockMagnification.clampStrength(2), 1)
        try equal(DockMagnification.clampStrength(.nan), 0)
        try equal(DockMagnification.maxScale(for: 0), 1)
        try check(abs(DockMagnification.maxScale(for: 1) - 1.65) < 0.0001, "full strength peaks at 1.65x")
        try check(abs(DockMagnification.maxScale(for: 0.5) - 1.325) < 0.0001, "half strength peaks at 1.325x")

        let radius: CGFloat = 160
        try check(abs(DockMagnification.falloff(distance: 0, radius: radius) - 1) < 0.0001, "peak at pointer")
        try check(abs(DockMagnification.falloff(distance: radius / 2, radius: radius) - 0.5) < 0.0001, "half at radius midpoint")
        try equal(DockMagnification.falloff(distance: radius, radius: radius), 0, "zero at influence edge")
        try equal(DockMagnification.falloff(distance: radius * 2, radius: radius), 0, "zero beyond influence")
        try check(abs(DockMagnification.falloff(distance: -radius / 2, radius: radius) - 0.5) < 0.0001, "symmetric falloff")
        let quarter = DockMagnification.falloff(distance: radius / 4, radius: radius)
        let threeQuarter = DockMagnification.falloff(distance: radius * 0.75, radius: radius)
        try check(quarter > 0.5 && threeQuarter > 0 && threeQuarter < 0.5, "monotonic bell")
        try check(DockMagnification.influenceRadius(iconSize: 64, spacing: 10) > DockMagnification.influenceRadius(iconSize: 48, spacing: 10), "larger icons pull in more neighbours")
    }),

    ("magnification.identityWhenOffMissingOrOutOfRange", {
        let cells = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 5)
        let baseSpan: CGFloat = 5 * 48 + 4 * 10 // 280
        let off = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 0, pointer: 120)
        try equal(off.scales, Array(repeating: 1, count: 5), "strength 0 is identity")
        try equal(off.offsets, Array(repeating: 0, count: 5))
        try equal(off.totalSpan, baseSpan)
        try equal(off.spacing, 10)
        try equal(off.amplitude, 0)

        let idle = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: nil)
        try equal(idle.scales, Array(repeating: 1, count: 5), "no pointer is identity")
        try equal(idle.offsets, Array(repeating: 0, count: 5))
        try equal(idle.peakScale, 1.65)

        let away = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: -1000)
        try equal(away.scales, Array(repeating: 1, count: 5), "pointer far away is identity")
        try equal(away.offsets, Array(repeating: 0, count: 5))

        let empty = DockMagnification.layout(cells: [], spacing: 10, iconSize: 48, strength: 1, pointer: 0)
        try check(empty.scales.isEmpty && empty.offsets.isEmpty, "empty strip stays empty")
    }),

    ("magnification.separatorsStayFixedWhileTilesTaper", {
        let cells = [
            DockMagnifyCell(along: 48, cross: 48),
            DockMagnifyCell(along: 16, cross: 32, scales: false),
            DockMagnifyCell(along: 48, cross: 48)
        ]
        // Base layout: cell starts 12, 70, 96; centers 36, 78, 120 (content length = 48+10+16+10+48+24 = 156).
        let layout = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: 78)
        try equal(layout.scale(at: 1), 1, "separator never magnifies")
        try check(layout.scale(at: 0) > 1 && layout.scale(at: 2) > 1, "neighbouring tiles enlarge")
        try check(abs(layout.scale(at: 0) - layout.scale(at: 2)) < 0.0001, "symmetric around separator")
        // Tiles grow outward into the gaps/padding while the divider under the cursor stays put.
        let leftTileLeftEdge = 36 + layout.offset(at: 0) - 48 * layout.scale(at: 0) / 2
        let rightTileRightEdge = 120 + layout.offset(at: 2) + 48 * layout.scale(at: 2) / 2
        try check(leftTileLeftEdge < 12 - 0.1, "left tile grows outward away from the separator")
        try check(rightTileRightEdge > 144 + 0.1, "right tile grows outward away from the separator")
        let separatorCenter = 78 + layout.offset(at: 1)
        try check(abs(separatorCenter - 78) < 0.01, "mapped pointer stays under the cursor")
    }),

    ("magnification.pointerCenteredItemKeepsCursorAndNeighboursTaper", {
        let cells = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 9)
        let pointer: CGFloat = 268 // center of index 4: 12 + 4 * (48 + 10) + 24
        let layout = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: pointer)

        try check(abs(layout.scale(at: 4) - 1.65) < 0.0001, "pointer item reaches full peak")
        try check(abs(layout.amplitude - 1) < 0.0001, "nine items have enough gap budget for full strength")
        try check(layout.scale(at: 3) > layout.scale(at: 2) && layout.scale(at: 2) > 1, "neighbours taper outwards")
        try check(abs(layout.scale(at: 3) - layout.scale(at: 5)) < 0.0001, "symmetric scales")
        try check(abs(layout.scale(at: 2) - layout.scale(at: 6)) < 0.0001, "symmetric distant scales")
        try equal(layout.scale(at: 0), 1)
        try equal(layout.scale(at: 1), 1)
        try equal(layout.scale(at: 7), 1)
        try equal(layout.scale(at: 8), 1)

        let centersBefore = (0..<9).map { 12 + CGFloat($0) * 58 + 24 }
        let centersAfter = (0..<9).map { centersBefore[$0] + layout.offset(at: $0) }
        try check(abs(centersAfter[4] - pointer) < 0.01, "hovered center stays under the pointer")
        try check(abs(layout.offset(at: 3) + layout.offset(at: 5)) < 0.01, "neighbours spread symmetrically")
        try check(layout.offset(at: 3) < 0 && layout.offset(at: 5) > 0, "left neighbour shifts left, right shifts right")
        try check(layout.spacing < 10 && layout.spacing >= 0, "gaps shrink before overflowing")
        let availableSpan: CGFloat = (9 * 48 + 8 * 10) + 16
        try check(layout.totalSpan <= availableSpan + 0.01, "row stays inside the strip")
        for index in 0..<8 {
            let left = centersAfter[index] + 48 * layout.scale(at: index) / 2
            let right = centersAfter[index + 1] - 48 * layout.scale(at: index + 1) / 2
            try check(right - left >= -0.01, "scaled tiles never overlap")
            try check(centersAfter[index] < centersAfter[index + 1], "visual order preserved")
        }
    }),

    ("magnification.edgeItemsPinToPillBounds", {
        let cells = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 9)
        let leftPointer: CGFloat = 36 // center of index 0
        let layout = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: leftPointer)
        try check(abs(layout.scale(at: 0) - 1.65) < 0.0001, "edge item still reaches full peak")
        try check(layout.scale(at: 1) > layout.scale(at: 2) && layout.scale(at: 2) > 1, "falloff tapers from the edge item")
        try equal(layout.scale(at: 3), 1, "cells beyond the influence radius stay untouched")
        let firstLeftEdge = 36 + layout.offset(at: 0) - 48 * layout.scale(at: 0) / 2
        try check(abs(firstLeftEdge - DockMagnification.minEndInset) < 0.01, "row clamps to the leading inset")
        let lastCenter = 12 + 8 * 58 + 24 + layout.offset(at: 8)
        let lastRightEdge = lastCenter + 48 * layout.scale(at: 8) / 2
        let contentLength: CGFloat = 9 * 48 + 8 * 10 + 24
        try check(lastRightEdge <= contentLength - DockMagnification.minEndInset + 0.01, "row stays inside trailing edge")

        let rightPointer: CGFloat = 36 + 8 * 58
        let mirrored = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: rightPointer)
        try check(abs(mirrored.scale(at: 8) - 1.65) < 0.0001, "last item peaks symmetrically")
        let mirroredLastRightEdge = (36 + 8 * 58) + mirrored.offset(at: 8) + 48 * mirrored.scale(at: 8) / 2
        try check(abs(mirroredLastRightEdge - (contentLength - DockMagnification.minEndInset)) < 0.01, "trailing edge clamps symmetrically")
    }),

    ("magnification.attenuatesWhenGapsAndPaddingAreExhausted", {
        let four = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 4)
        let layout = DockMagnification.layout(cells: four, spacing: 0, iconSize: 48, strength: 1, pointer: 84)
        try check(layout.amplitude > 0 && layout.amplitude < 1, "tight spacing attenuates the scale curve")
        try check(layout.scale(at: 1) > 1 && layout.scale(at: 1) < 1.65, "hovered item still grows, capped by available room")
        try equal(layout.spacing, 0, "no negative gaps")
        try check(abs(layout.totalSpan - (4 * 48 + 16)) < 0.01, "row fills the spare padding")

        // A single-icon dock is a common case (fresh dock with just Launchpad): it must still
        // magnify using the padding on both ends instead of looking disabled.
        let single = [DockMagnifyCell(along: 48, cross: 48)]
        let one = DockMagnification.layout(cells: single, spacing: 10, iconSize: 48, strength: 1, pointer: 36)
        try check(one.scale(at: 0) > 1.3, "single item magnifies using end padding")
        try check(one.scale(at: 0) < 1.65, "single item cannot exceed the pill length")
        try check(abs(one.offset(at: 0)) < 0.01, "single item stays centered")
        try check(abs(one.totalSpan - (48 + 16)) < 0.01, "single item fills available span")

        // Tight docks keep the hovered item at full strength by narrowing the influence radius
        // (fewer neighbours grow) instead of flattening the whole curve.
        let five = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 5)
        // Base centers 36, 94, 152, 210, 268; budget = 4 gaps * 10 + 16 padding = 56.
        let tight = DockMagnification.layout(cells: five, spacing: 10, iconSize: 48, strength: 1, pointer: 152)
        try check(abs(tight.scale(at: 2) - 1.65) < 0.0001, "hovered item keeps full 1.65x when budget allows")
        try check(tight.scale(at: 1) > 1 && tight.scale(at: 1) < 1.448, "neighbours taper below the wide-radius scale")
        try check(abs(tight.scale(at: 1) - tight.scale(at: 3)) < 0.0001, "symmetric narrowed neighbours")
        try equal(tight.scale(at: 0), 1, "far neighbours are dropped first")
        try equal(tight.scale(at: 4), 1, "far neighbours are dropped first on both sides")
        try equal(tight.amplitude, 1, "full curve amplitude kept while radius can absorb the fit")
        try check(tight.totalSpan <= 5 * 48 + 4 * 10 + 16 + 0.01, "row still fits the strip")
        try check(tight.spacing < 1, "narrowed fit consumes the gap budget")

        // Zero spacing with several items still gives a recognisable 1.33x on the hovered tile.
        let fourAtZero = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 4)
        let zero = DockMagnification.layout(cells: fourAtZero, spacing: 0, iconSize: 48, strength: 1, pointer: 84)
        try check(zero.scale(at: 1) > 1.3, "zero-spacing dock still magnifies the hovered item clearly")
        try equal(zero.scale(at: 0), 1, "neighbours stay put when no room is available")
        try equal(zero.scale(at: 2), 1, "neighbours stay put when no room is available")
        try check(abs(zero.offset(at: 1)) < 0.01, "hovered item stays centered under the pointer")
    }),

    ("magnification.stageHeadroomAndFrameGrowAwayFromEdge", {
        let cells = Array(repeating: DockMagnifyCell(along: 48, cross: 48), count: 5)
        try equal(DockMagnification.stageHeadroom(stripThickness: 76, cells: cells, strength: 0), 0, "magnification off needs no stage")
        try equal(DockMagnification.stageHeadroom(stripThickness: 76, cells: cells, strength: 1), 20, "48pt tile at 1.65x overflows a 76pt pill by 17.2pt")
        // A requested strip height taller than the magnified tile needs no extra room.
        try equal(DockMagnification.stageHeadroom(stripThickness: 160, cells: cells, strength: 1), 0, "tall strip already contains the zoom")

        let labeledCells = [DockMagnifyCell(along: 88, cross: 69)]
        try equal(DockMagnification.stageHeadroom(stripThickness: 97, cells: labeledCells, strength: 1), 33, "labels included in tile scale")
        let verticalLabeled = [DockMagnifyCell(along: 69, cross: 88)]
        try equal(DockMagnification.stageHeadroom(stripThickness: 116, cells: verticalLabeled, strength: 1), 46, "vertical labelled tile needs more headroom")
        let fixedOnly = [DockMagnifyCell(along: 16, cross: 32, scales: false)]
        try equal(DockMagnification.stageHeadroom(stripThickness: 64, cells: fixedOnly, strength: 1), 0, "fixed separators never need headroom")

        let strip = CGRect(x: 100, y: 50, width: 300, height: 76)
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .bottom, headroom: 20), CGRect(x: 100, y: 50, width: 300, height: 96), "bottom grows upward")
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .top, headroom: 20), CGRect(x: 100, y: 30, width: 300, height: 96), "top grows downward")
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .left, headroom: 20), CGRect(x: 100, y: 50, width: 320, height: 76), "left grows rightward")
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .right, headroom: 20), CGRect(x: 80, y: 50, width: 320, height: 76), "right grows leftward")
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .bottom, headroom: 0), strip)
        try equal(DockMagnification.stageFrame(stripFrame: strip, edge: .top, headroom: -5), strip, "negative headroom ignored")

        let bottomDock = DockConfig(edge: .bottom, pinned: [.launcher] + (0..<4).map { .app("a.\($0)") }, appearance: DockAppearance(magnification: 1))
        try equal(DockMagnification.stageHeadroom(for: bottomDock), 20)
        let offDock = DockConfig(edge: .bottom, pinned: bottomDock.pinned, appearance: DockAppearance(magnification: 0))
        try equal(DockMagnification.stageHeadroom(for: offDock), 0)
    }),

    ("magnification.segmentsSharedWithMetricsAndMirroredWindows", {
        let folderID = UUID()
        let pins: [PinnedItem] = [.launcher, .app("a"), .separator, .folder(folderID), .trash]
        for edge in Edge.allCases {
            for labels in [false, true] {
                for mirrors in [0, 1, 2] {
                    let segments = DockStripCalculator.segments(edge: edge, iconSize: 48, showLabels: labels, pinned: pins, mirroredWindowCount: mirrors)
                    let metrics = DockStripCalculator.metrics(edge: edge, iconSize: 48, spacing: 10, showLabels: labels, pinned: pins, mirroredWindowCount: mirrors)
                    let span = segments.reduce(CGFloat(0)) { $0 + $1.along } + 10 * CGFloat(max(0, segments.count - 1)) + 2 * DockStripCalculator.padding
                    try equal(span, metrics.length, "segments reproduce strip length (edge \(edge) labels \(labels) mirrors \(mirrors))")
                    let expectedSegments = pins.count + (mirrors > 0 ? 1 : 0) + mirrors
                    try equal(segments.count, expectedSegments, "one cell per rendered item")
                    for (offset, segment) in segments.enumerated() {
                        if offset < pins.count, pins[offset] == .separator {
                            try equal(segment.magnifies, false, "pinned separator is fixed")
                        }
                    }
                    let dock = DockConfig(edge: edge, pinned: pins, appearance: DockAppearance(iconSize: 48, spacing: 10, magnification: 1, showLabels: labels))
                    let cells = DockMagnification.cells(for: dock, mirroredWindowCount: mirrors)
                    try equal(cells.count, segments.count)
                    let layout = DockMagnification.layout(for: dock, mirroredWindowCount: mirrors, pointer: 40)
                    let explicit = DockMagnification.layout(cells: cells, spacing: 10, iconSize: 48, strength: 1, pointer: 40)
                    try equal(layout, explicit, "dock convenience layout matches explicit cells")
                    try check(layout.scale(at: 0) > 1, "tile under the pointer magnifies")
                }
            }
        }

        // Mirrored windows join the layout after the fixed divider and scale like folder-like tiles.
        let dock = DockConfig(
            edge: .bottom,
            pinned: [.launcher, .app("a")],
            appearance: DockAppearance(iconSize: 48, spacing: 10, magnification: 1, showLabels: false),
            behavior: DockBehavior(showMinimizedWindows: true)
        )
        let cells = DockMagnification.cells(for: dock, mirroredWindowCount: 1)
        try equal(cells.count, 4, "two pins + divider + one mirrored window")
        try equal(cells[2].scales, false, "mirror divider stays fixed")
        try equal(cells[3].scales, true, "mirrored window tile magnifies")
        let layout = DockMagnification.layout(for: dock, mirroredWindowCount: 1, pointer: 12 + 58 + 24)
        try equal(layout.scale(at: 2), 1, "divider does not scale")
        try check(layout.scale(at: 3) > 1, "mirrored tile scales alongside pinned tiles")
        let layoutMirroredCount = DockMagnification.layout(for: dock, mirroredWindowCount: 0, pointer: 12 + 58 + 24).scales.count
        try equal(layoutMirroredCount, 2, "layout follows mirrored window count")
    }),

    ("magnification.overlayBaseFramesAlignWithStripOnEveryEdge", {
        let pins: [PinnedItem] = [.launcher, .app("a"), .app("b"), .separator, .app("c")]
        let labels = [false, true]
        let gap: CGFloat = 8
        for edge in Edge.allCases {
            for showLabels in labels {
                let dock = DockConfig(
                    edge: edge,
                    pinned: pins,
                    appearance: DockAppearance(iconSize: 48, spacing: gap, magnification: 1, showLabels: showLabels),
                    behavior: DockBehavior(showMinimizedWindows: true)
                )
                let metrics = DockStripCalculator.metrics(for: dock, mirroredWindowCount: 1)
                let pillSize = edge.isVertical
                    ? CGSize(width: metrics.thickness, height: metrics.length)
                    : CGSize(width: metrics.length, height: metrics.thickness)
                let headroom = DockMagnification.stageHeadroom(for: dock, mirroredWindowCount: 1)
                let stripFrame = CGRect(x: 100, y: 200, width: pillSize.width, height: pillSize.height)
                let stageFrame = DockMagnification.stageFrame(stripFrame: stripFrame, edge: edge, headroom: headroom)
                let cells = DockMagnification.cells(for: dock, mirroredWindowCount: 1)
                let frames = DockMagnifyOverlayGeometry.baseFrames(
                    edge: edge,
                    pillSize: pillSize,
                    headroom: headroom,
                    spacing: gap,
                    cells: cells,
                    contentOrigin: .zero,
                    stageSize: stageFrame.size
                )
                try equal(frames.count, cells.count, "one overlay frame per cell (edge \(edge) labels \(showLabels))")
                let pill = CGRect(
                    x: stripFrame.minX - stageFrame.minX,
                    y: stripFrame.minY - stageFrame.minY,
                    width: stripFrame.width,
                    height: stripFrame.height
                )
                let pad = DockStripCalculator.padding
                if edge.isVertical {
                    try check(abs(frames[0].frame.maxY - (pill.maxY - pad)) < 0.001, "first vertical cell starts at the top padding (edge \(edge))")
                    try check(abs(frames[frames.count - 1].frame.minY - (pill.minY + pad)) < 0.001, "last vertical cell ends at the bottom padding (edge \(edge))")
                    for (index, entry) in frames.enumerated() {
                        try check(abs(entry.center.x - pill.midX) < 0.001, "vertical cell \(index) centered across pill")
                        try check(pill.minX <= entry.frame.minX && entry.frame.maxX <= pill.maxX, "vertical cell stays inside pill cross-axis")
                    }
                } else {
                    try check(abs(frames[0].frame.minX - (pill.minX + pad)) < 0.001, "first horizontal cell starts at the leading padding (edge \(edge))")
                    try check(abs(frames[frames.count - 1].frame.maxX - (pill.maxX - pad)) < 0.001, "last horizontal cell ends at the trailing padding (edge \(edge))")
                    for (index, entry) in frames.enumerated() {
                        try check(abs(entry.center.y - pill.midY) < 0.001, "horizontal cell \(index) centered across pill")
                        try check(pill.minY <= entry.frame.minY && entry.frame.maxY <= pill.maxY, "horizontal cell stays inside pill cross-axis")
                    }
                }
                // Consecutive cells keep the dock spacing.
                for index in 1..<frames.count {
                    let delta = edge.isVertical
                        ? frames[index - 1].frame.minY - frames[index].frame.maxY
                        : frames[index].frame.minX - frames[index - 1].frame.maxX
                    try check(abs(delta - gap) < 0.001, "adjacent cells keep spacing (edge \(edge) index \(index))")
                }
                // A scroll offset shifts every cell along the strip axes (y is negated for AppKit y-up).
                let shifted = DockMagnifyOverlayGeometry.baseFrames(
                    edge: edge,
                    pillSize: pillSize,
                    headroom: headroom,
                    spacing: gap,
                    cells: cells,
                    contentOrigin: CGPoint(x: 5, y: 7),
                    stageSize: stageFrame.size
                )
                for index in 0..<frames.count {
                    try check(abs(shifted[index].frame.minX - (frames[index].frame.minX + 5)) < 0.001, "content origin shifts x")
                    try check(abs(shifted[index].frame.minY - (frames[index].frame.minY - 7)) < 0.001, "top-left content origin y-down shifts AppKit y by -7")
                }
            }
        }
        let empty = DockMagnifyOverlayGeometry.baseFrames(edge: .bottom, pillSize: .zero, headroom: 0, spacing: 0, cells: [], contentOrigin: .zero, stageSize: CGSize(width: 100, height: 100))
        try check(empty.isEmpty, "no cells produce no frames")
    }),

    ("magnification.overlayLayerPlacementAnchorsEdgesAndAppliesAxisOffset", {
        let size = CGSize(width: 40, height: 30)
        let center = CGPoint(x: 300, y: 200)
        let baseX = center.x - 20
        let baseY = center.y - 15
        let scale: CGFloat = 1.5
        let scaledW = size.width * scale
        let scaledH = size.height * scale
        let offset: CGFloat = 12

        // Top edge: top side fixed, horizontally centered then offset along +x (AppKit y-up).
        let top = DockMagnifyOverlayGeometry.layerPlacement(edge: .top, cellSize: size, baseCenter: center, scale: scale, offset: offset, scales: true)
        try equal(top.scale, scale)
        try check(abs((top.origin.y + scaledH) - (baseY + size.height)) < 0.001, "top edge stays anchored at the screen-edge side")
        try check(abs((top.origin.x + scaledW / 2) - (center.x + offset)) < 0.001, "top tile stays centered across and moves along x")

        // Bottom edge: bottom side fixed, grows up, offset along +x.
        let bottom = DockMagnifyOverlayGeometry.layerPlacement(edge: .bottom, cellSize: size, baseCenter: center, scale: scale, offset: offset, scales: true)
        try check(abs(bottom.origin.y - baseY) < 0.001, "bottom edge stays anchored")
        try check(abs((bottom.origin.x + scaledW / 2) - (center.x + offset)) < 0.001, "bottom tile moves along x")

        // Left edge: left side fixed, vertically centered then moved down (-y) for a +offset.
        let left = DockMagnifyOverlayGeometry.layerPlacement(edge: .left, cellSize: size, baseCenter: center, scale: scale, offset: offset, scales: true)
        try check(abs(left.origin.x - baseX) < 0.001, "left edge stays anchored")
        try check(abs((left.origin.y + scaledH / 2) - (center.y - offset)) < 0.001, "left tile moves down along the vertical axis")

        // Right edge: right side fixed, grows left, offset moves down.
        let right = DockMagnifyOverlayGeometry.layerPlacement(edge: .right, cellSize: size, baseCenter: center, scale: scale, offset: offset, scales: true)
        try check(abs((right.origin.x + scaledW) - (baseX + size.width)) < 0.001, "right edge stays anchored")
        try check(abs((right.origin.y + scaledH / 2) - (center.y - offset)) < 0.001, "right tile moves down along the vertical axis")

        // Separators/divider never scale or shift.
        let fixed = DockMagnifyOverlayGeometry.layerPlacement(edge: .bottom, cellSize: size, baseCenter: center, scale: scale, offset: offset, scales: false)
        try equal(fixed.scale, 1)
        try equal(fixed.origin.x, baseX)
        try equal(fixed.origin.y, baseY)

        // Non-finite inputs degrade to identity instead of poisoning layer geometry.
        let unsafe = DockMagnifyOverlayGeometry.layerPlacement(edge: .top, cellSize: size, baseCenter: center, scale: .nan, offset: .infinity, scales: true)
        try equal(unsafe.scale, 1)
        try equal(unsafe.origin.x, baseX)
        try equal(unsafe.origin.y, baseY)
    }),

    ("magnification.overlayTileIdentityTracksBadgeRunningAndTitles", {
        typealias Identity = DockMagnifyOverlayIdentity
        let app = AppItem(bundleID: "com.example.chat", name: "Chat", path: "/Applications/Chat.app")
        let appItem = PinnedItem.app(app.bundleID)
        let defaultApp = app
        func pinnedKey(
            app: AppItem? = nil,
            isRunning: Bool = false,
            badge: String? = nil,
            language: AppLanguage = .simplifiedChinese
        ) -> String {
            Identity.pinnedStateKey(
                for: appItem,
                app: app ?? defaultApp,
                folder: nil,
                isRunning: isRunning,
                badge: badge,
                language: language
            )
        }
        let base = pinnedKey()
        try equal(base, pinnedKey(), "same inputs produce the same identity key")
        try check(base != pinnedKey(badge: "2"), "a new badge must force the overlaid tile to repaint")
        try check(pinnedKey(badge: "2") != pinnedKey(badge: "22"), "changed badge values must differ")
        try check(base != pinnedKey(isRunning: true), "running indicator changes must force a repaint")
        var renamed = app
        renamed.name = "Chat 2"
        try check(pinnedKey(app: renamed) != base, "localized name changes must force a repaint")
        var missing = app
        missing.isMissing = true
        try check(pinnedKey(app: missing) != base, "missing state changes must force a repaint")
        try check(pinnedKey(language: .english) != base, "language changes must force a repaint")

        let folderID = UUID()
        let folder = AppFolder(id: folderID, name: "Work", appIDs: [app.bundleID])
        let folderKey = Identity.pinnedStateKey(for: .folder(folderID), app: nil, folder: folder, isRunning: false, badge: nil, language: .simplifiedChinese)
        var renamedFolder = folder
        renamedFolder.name = "Play"
        try check(
            Identity.pinnedStateKey(for: .folder(folderID), app: nil, folder: renamedFolder, isRunning: false, badge: nil, language: .simplifiedChinese) != folderKey,
            "folder rename must force a repaint"
        )
        try check(
            Identity.pinnedStateKey(for: .launcher, app: nil, folder: nil, isRunning: false, badge: nil, language: .english)
                != Identity.pinnedStateKey(for: .launcher, app: nil, folder: nil, isRunning: false, badge: nil, language: .simplifiedChinese),
            "launcher tooltip/name language change must force a repaint"
        )
        try equal(
            Identity.pinnedStateKey(for: .separator, app: nil, folder: nil, isRunning: false, badge: "ignored", language: .english),
            "separator",
            "separators have no model-derived content"
        )

        let transient = Identity.transientStateKey(appID: app.bundleID, name: "Chat", libraryApp: app, badge: nil, language: .english)
        try check(
            transient != Identity.transientStateKey(appID: app.bundleID, name: "Chat", libraryApp: app, badge: "2", language: .english),
            "transient tile badge changes must force a repaint"
        )
        try check(
            transient != Identity.transientStateKey(appID: app.bundleID, name: "Chat 2", libraryApp: app, badge: nil, language: .english),
            "transient tile name changes must force a repaint"
        )
        let entry = MinimizedWindowEntry(id: "window-1", pid: 42, bundleID: "com.example.chat", appName: "Chat", title: "Hello")
        try equal(Identity.minimizedStateKey(entry, language: .english), Identity.minimizedStateKey(entry, language: .english))
        let otherTitle = MinimizedWindowEntry(id: "window-1", pid: 42, bundleID: "com.example.chat", appName: "Chat", title: "Other")
        try check(Identity.minimizedStateKey(otherTitle, language: .english) != Identity.minimizedStateKey(entry, language: .english), "minimized window title changes must force a repaint")
        try check(Identity.minimizedStateKey(entry, language: .simplifiedChinese) != Identity.minimizedStateKey(entry, language: .english), "minimized tile language changes must force a repaint")
    })
]

let launchBounceTests: [(String, () throws -> Void)] = [
    ("launchBounce.policyAmplitudeAndEligibility", {
        try equal(LaunchBouncePolicy.amplitude(iconSize: 48), 12, "default strip icon hops 12pt")
        try equal(LaunchBouncePolicy.amplitude(iconSize: 16), LaunchBouncePolicy.minimumAmplitude)
        try equal(LaunchBouncePolicy.amplitude(iconSize: 200), LaunchBouncePolicy.maximumAmplitude)
        try equal(LaunchBouncePolicy.amplitude(iconSize: 0), LaunchBouncePolicy.minimumAmplitude)
        try check(LaunchBouncePolicy.amplitude(iconSize: 58) <= LaunchBouncePolicy.maximumAmplitude, "never exceeds the cap")
        // The strip always reserves 14pt between tile artwork and the pill edge, so the peak
        // hop must stay within that margin or the clipped strip surface would cut it off.
        try check(LaunchBouncePolicy.maximumAmplitude <= DockStripCalculator.padding + DockStripCalculator.thicknessExtra / 2, "peak hop fits inside the strip margin")
        try check(LaunchBouncePolicy.minimumDuration >= 2 * LaunchBouncePolicy.hopDuration, "at least one full hop out and back")
        try check(LaunchBouncePolicy.maximumDuration > LaunchBouncePolicy.minimumDuration, "cap exceeds minimum")

        try check(LaunchBouncePolicy.shouldBounce(isRunning: false, requiresReopen: false, reduceMotion: false), "launching a non-running app bounces")
        try check(!LaunchBouncePolicy.shouldBounce(isRunning: true, requiresReopen: false, reduceMotion: false), "running app is activated, not launched")
        try check(!LaunchBouncePolicy.shouldBounce(isRunning: false, requiresReopen: true, reduceMotion: false), "reopen-only apps (Finder) never bounce")
        try check(!LaunchBouncePolicy.shouldBounce(isRunning: false, requiresReopen: false, reduceMotion: true), "Reduce Motion skips the hop")
    }),
    ("launchBounce.trackerHoldsMinimumThenStopsAfterFinishedLaunching", {
        var tracker = LaunchBounceTracker(minimumDuration: 0.9, maximumDuration: 3.0)
        try check(tracker.begin("com.example.fast", now: 10), "begins tracking")
        try check(!tracker.begin("com.example.fast", now: 10.05), "a second click during launch never restarts the bounce")
        try check(tracker.isBouncing("com.example.fast", now: 10.1), "bouncing while waiting for finish")
        try check(tracker.markFinishedLaunching("com.example.fast", now: 10.2), "records finished launching")
        try check(!tracker.markFinishedLaunching("com.example.fast", now: 10.3), "only the first finish time counts")
        try check(tracker.isBouncing("com.example.fast", now: 10.89), "a fast launch still completes the minimum bounce")
        try equal(tracker.prune(now: 10.89), [])
        try check(!tracker.isBouncing("com.example.fast", now: 10.9), "stops at the minimum window")
        try equal(tracker.prune(now: 10.9), ["com.example.fast"])
        try check(tracker.entries.isEmpty, "pruned entry is gone")
    }),
    ("launchBounce.trackerKeepsBouncingUntilSlowLaunchFinishes", {
        var tracker = LaunchBounceTracker(minimumDuration: 0.9, maximumDuration: 3.0)
        try check(tracker.begin("com.example.slow", now: 20), "begins tracking slow launch")
        try check(tracker.isBouncing("com.example.slow", now: 20.9), "still launching after the minimum window")
        try check(tracker.isBouncing("com.example.slow", now: 21.5), "continues past the minimum while not finished")
        try equal(tracker.prune(now: 21.5), [])
        try check(tracker.markFinishedLaunching("com.example.slow", now: 21.6), "records slow finish")
        try check(tracker.isBouncing("com.example.slow", now: 21.59), "still bouncing just before the finish time")
        try equal(tracker.endTime(for: tracker.entries["com.example.slow"]!), 21.6, "end time follows finished launching once past the minimum")
        try check(!tracker.isBouncing("com.example.slow", now: 21.6), "stops once the process reports finished launching")
        try equal(tracker.prune(now: 21.6), ["com.example.slow"])
        try check(tracker.entries.isEmpty, "finished entry is pruned")
    }),
    ("launchBounce.trackerCapsSlowLaunchesAndCancelsFailures", {
        var tracker = LaunchBounceTracker(minimumDuration: 0.9, maximumDuration: 3.0)
        try check(tracker.begin("com.example.hung", now: 30), "begins tracking hung launch")
        try check(tracker.isBouncing("com.example.hung", now: 32.99), "keeps bouncing until the hard cap")
        try equal(tracker.prune(now: 32.99), [])
        try check(!tracker.isBouncing("com.example.hung", now: 33.0), "hard cap stops a bounce that never reports finished launching")
        try equal(tracker.prune(now: 33.0), ["com.example.hung"])

        try check(tracker.begin("com.example.slower", now: 40), "begins second slow launch")
        try check(tracker.markFinishedLaunching("com.example.slower", now: 44), "finish recorded after the cap")
        try equal(tracker.endTime(for: tracker.entries["com.example.slower"]!), 43.0, "a late finish never extends past the cap")

        try check(tracker.begin("com.example.fail", now: 50), "begins failing launch")
        try check(tracker.cancel("com.example.fail"), "cancel removes the entry")
        try check(!tracker.isBouncing("com.example.fail", now: 50.1), "cancelled launch stops immediately")
        try check(!tracker.cancel("com.example.fail"), "cancel is idempotent")
    }),
    ("launchBounce.edgeOffsetsHopAwayFromTheEdge", {
        try equal(Edge.left.launchBounceOffset(amplitude: 12), CGSize(width: 12, height: 0))
        try equal(Edge.right.launchBounceOffset(amplitude: 12), CGSize(width: -12, height: 0))
        try equal(Edge.bottom.launchBounceOffset(amplitude: 12), CGSize(width: 0, height: -12))
        try equal(Edge.top.launchBounceOffset(amplitude: 12), CGSize(width: 0, height: 12))
        for edge in Edge.allCases {
            let offset = edge.launchBounceOffset(amplitude: 10)
            try equal(abs(offset.width) + abs(offset.height), 10, "hop moves only across the dock thickness (\(edge))")
            try equal(edge.isVertical, abs(offset.width) > 0, "vertical docks hop horizontally, horizontal docks hop vertically")
        }
    })
]

// MARK: - Running app menus (Accessibility)

final class AppMenuTestScheduler {
    private struct Item {
        let due: TimeInterval
        let sequence: Int
        let work: () -> Void
    }

    private var items: [Item] = []
    private var current: TimeInterval = 0
    private var nextSequence = 0
    private(set) var scheduledDelays: [TimeInterval] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        scheduledDelays.append(delay)
        items.append(Item(due: current + max(0, delay), sequence: nextSequence, work: work))
        nextSequence += 1
    }

    @discardableResult
    func runNext() -> Bool {
        guard let index = items.indices.min(by: {
            let lhs = items[$0]
            let rhs = items[$1]
            return lhs.due != rhs.due ? lhs.due < rhs.due : lhs.sequence < rhs.sequence
        }) else { return false }
        let item = items.remove(at: index)
        current = max(current, item.due)
        item.work()
        return true
    }

    var pendingCount: Int { items.count }

    func drain(limit: Int = 64) {
        var steps = 0
        while pendingCount > 0, steps < limit {
            _ = runNext()
            steps += 1
        }
    }
}

func appMenuTestRawMenu(_ title: String, items: [AppMenuRawItem]) -> AppMenuRawItem {
    AppMenuRawItem(role: .menuBarItem, title: title, children: [
        AppMenuRawItem(role: .menu, title: "", children: items)
    ])
}

func appMenuTestTree(_ title: String, nodeID: String = "0.1.0", leaf: String = "Do Thing") -> [AppMenuNode] {
    [
        AppMenuNode(
            id: "0",
            title: title,
            kind: .submenu([AppMenuNode(id: nodeID, title: leaf, kind: .item)])
        )
    ]
}

func appMenuTestLeafTitles(_ nodes: [AppMenuNode]) -> [String] {
    var titles: [String] = []
    for node in nodes {
        switch node.kind {
        case .separator:
            break
        case .item:
            titles.append(node.title)
        case .submenu(let children):
            titles += appMenuTestLeafTitles(children)
        }
    }
    return titles
}

let appMenuTests: [(String, () throws -> Void)] = [
    ("appMenu.builderFiltersAppleAlternatesSeparatorsAndHiddenContainers", {
        let apple = appMenuTestRawMenu("Apple", items: [
            AppMenuRawItem(title: "Sleep", isEnabled: false)
        ])
        let file = AppMenuRawItem(uid: "file", role: .menuBarItem, title: " File \n", children: [
            AppMenuRawItem(role: .menu, title: "", children: [
                AppMenuRawItem(uid: "file.new", title: "New Window", commandChar: "n", commandModifiers: 0),
                AppMenuRawItem(uid: "file.alt", title: "New Window", commandChar: "n", commandModifiers: 2),
                AppMenuRawItem(uid: "file.sep1", title: "", isEnabled: false),
                AppMenuRawItem(uid: "file.sep2", title: "  ", isEnabled: false),
                AppMenuRawItem(uid: "file.close", title: "Close Window", isEnabled: false, commandChar: "w", commandModifiers: 0),
                AppMenuRawItem(uid: "file.tags", title: "", children: [AppMenuRawItem(role: .other, title: "Tags")]),
                AppMenuRawItem(uid: "file.radio", role: .other, title: "Radio"),
                AppMenuRawItem(uid: "file.sep3", title: "", isEnabled: false)
            ])
        ])
        let empty = appMenuTestRawMenu("Empty", items: [
            AppMenuRawItem(title: "", isEnabled: false),
            AppMenuRawItem(title: "   ", isEnabled: false)
        ])
        let menus = AppMenuBuilder.build(from: [apple, file, empty])
        try equal(menus.map(\.title), ["File"], "Apple / empty top-level menus are dropped and titles are trimmed")
        guard let items = menus.first?.children else { throw TestFailure(description: "File submenu missing") }
        try equal(items.map(\.title), ["New Window", "", "Close Window"], "alternates, hidden containers and repeated separators collapse")
        try equal(appMenuTestLeafTitles(menus), ["New Window", "Close Window"], "duplicate titles from Option alternates are removed")
        try check(items[0].id == "file.new" && items[2].id == "file.close", "raw uids become node ids")
        try equal(items[0].shortcut?.display, "⌘N")
        try equal(items[1].kind, .separator)
        try equal(items[2].isEnabled, false, "disabled state is preserved")
        try equal(items[2].shortcut?.display, "⌘W")
        let allIDs = items.map(\.id)
        try equal(Set(allIDs).count, allIDs.count, "ids are unique")
    }),
    ("appMenu.builderBuildsRecursiveSubmenusChecksAndMarks", {
        let view = appMenuTestRawMenu("View", items: [
            AppMenuRawItem(uid: "view.zoom", title: "Zoom", children: [
                AppMenuRawItem(role: .menu, title: "", children: [
                    AppMenuRawItem(uid: "view.zoom.in", title: "Zoom In", commandChar: "+", commandModifiers: 0),
                    AppMenuRawItem(uid: "view.zoom.actual", title: "Actual Size", commandChar: "0", commandModifiers: 0, markChar: "✓"),
                    AppMenuRawItem(uid: "view.zoom.deep", title: "Deep", children: [
                        AppMenuRawItem(role: .menu, title: "", children: [
                            AppMenuRawItem(uid: "view.zoom.deep.level", title: "Level 3", commandChar: "3", commandModifiers: 0)
                        ])
                    ])
                ])
            ]),
            AppMenuRawItem(uid: "view.empty", title: "Empty Submenu", children: [
                AppMenuRawItem(role: .menu, title: "", children: [AppMenuRawItem(title: "", isEnabled: false)])
            ]),
            AppMenuRawItem(uid: "view.disabled", title: "Disabled Item", isEnabled: false)
        ])
        let menus = AppMenuBuilder.build(from: [view])
        try equal(menus.map(\.title), ["View"])
        guard let items = menus.first?.children else { throw TestFailure(description: "View submenu missing") }
        try equal(items.map(\.title), ["Zoom", "Disabled Item"], "empty submenu is dropped")
        try equal(items[1].isEnabled, false)
        guard case .submenu(let zoomItems) = items[0].kind else { throw TestFailure(description: "Zoom is not a submenu") }
        try equal(zoomItems.map(\.title), ["Zoom In", "Actual Size", "Deep"])
        try equal(zoomItems[0].shortcut?.display, "⌘+")
        try equal(zoomItems[1].isChecked, true, "check mark becomes checked state")
        try equal(zoomItems[1].shortcut?.display, "⌘0")
        guard case .submenu(let deepItems) = zoomItems[2].kind else { throw TestFailure(description: "Deep is not a submenu") }
        try equal(deepItems.map(\.title), ["Level 3"])
        try equal(deepItems[0].shortcut?.display, "⌘3")
        try equal(appMenuTestLeafTitles(menus), ["Zoom In", "Actual Size", "Level 3", "Disabled Item"], "recursive leaves")
        var ids: [String] = []
        func collect(_ nodes: [AppMenuNode]) {
            for node in nodes {
                ids.append(node.id)
                if case .submenu(let children) = node.kind { collect(children) }
            }
        }
        collect(menus)
        try equal(Set(ids).count, ids.count, "auto-generated ids stay unique")
    }),
    ("appMenu.shortcutNormalizesModifiersAndSpecialKeys", {
        func shortcut(_ char: String, vk: Int? = nil, mods: Int? = 0) -> AppMenuShortcut? {
            AppMenuShortcut(commandChar: char, virtualKey: vk, rawModifiers: mods)
        }
        let commandT = shortcut("T")
        try equal(commandT?.key, "t", "letters normalize to lowercase")
        try equal(commandT?.display, "⌘T")
        try equal(commandT?.modifiers, [.command])
        try equal(commandT?.isKeyboardChord, true)

        try equal(shortcut("N", mods: 1)?.display, "⇧⌘N")
        try equal(shortcut("E", mods: 2)?.display, "⌥⌘E")
        try equal(shortcut("F", mods: 4)?.display, "⌃⌘F")
        try equal(shortcut("X", mods: 15)?.display, "⌃⌥⇧X")
        try check(shortcut("X", mods: 15)?.modifiers.contains(.command) == false, "NoCommand clears Command")

        let up = shortcut("", vk: 126, mods: 0)
        try equal(up?.specialKey, .upArrow)
        try equal(up?.display, "⌘↑")
        try equal(up?.isKeyboardChord, true)
        try equal(shortcut("", vk: 123, mods: 4)?.display, "⌃⌘←")
        let delete = shortcut("\u{8}", vk: 51, mods: 0)
        try equal(delete?.specialKey, .delete)
        try equal(delete?.display, "⌘⌫")
        let escape = shortcut("", vk: 53, mods: 2)
        try equal(escape?.specialKey, .escape)
        try equal(escape?.display, "⌥⌘⎋")

        let dictation = shortcut("🎤", vk: 128, mods: 8)
        try equal(dictation?.key, "🎤")
        try equal(dictation?.modifiers, [])
        try equal(dictation?.display, "🎤")
        try equal(dictation?.isKeyboardChord, false, "glyph pseudo-equivalent is not a chord")

        try equal(shortcut("", vk: 123, mods: 28), nil, "unknown Fn/Globe flag skips the shortcut")
        try equal(shortcut("", mods: 0), nil, "no character and no virtual key")
        try equal(shortcut("\u{E000}", vk: nil, mods: 0), nil, "Private Use scalars need a virtual key")
    }),
    ("appMenu.storeCachesSnapshotAndRefreshesInBackground", {
        let scheduler = AppMenuTestScheduler()
        var clock = Date(timeIntervalSince1970: 1_000)
        var readCalls: [(pid: pid_t, timeout: Float)] = []
        var results: [AppMenuReadResult] = [
            AppMenuReadResult(menus: appMenuTestTree("First"), elements: [:]),
            AppMenuReadResult(menus: appMenuTestTree("Second"), elements: [:])
        ]
        let store = AppMenuStore(
            configuration: AppMenuStoreConfiguration(refreshInterval: 2.0, launchRetryDelays: [0, 0.5, 1.5], readTimeout: 0.6),
            now: { clock },
            reader: { pid, timeout in
                readCalls.append((pid, timeout))
                return results.isEmpty ? nil : results.removeFirst()
            },
            presser: { _, _ in false },
            schedule: { delay, work in scheduler.schedule(delay, work) },
            isTrusted: { true }
        )
        try equal(store.state(for: "com.example.a"), .loading)

        store.prefetch(bundleID: "com.example.a", pid: 42)
        try equal(scheduler.scheduledDelays, [0, 0.5, 1.5], "launch prefetch schedules the retry chain")
        try equal(readCalls.count, 0, "prefetch never reads synchronously")
        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(readCalls.count, 1)
        try equal(readCalls.first?.pid, 42)
        try equal(readCalls.first?.timeout, 0.6)
        try equal(store.state(for: "com.example.a"), .ready(appMenuTestTree("First")))
        try equal(store.snapshot(for: "com.example.a")?.readAt, Date(timeIntervalSince1970: 1_000))

        scheduler.drain()
        try equal(readCalls.count, 1, "retry chain stops once a snapshot exists")

        clock = clock.addingTimeInterval(10)
        store.requestRefresh(bundleID: "com.example.a", pid: 42)
        try equal(scheduler.pendingCount, 1, "stale snapshot schedules one background refresh")
        try equal(store.state(for: "com.example.a"), .ready(appMenuTestTree("First")), "cache is served while refreshing")
        _ = scheduler.runNext()
        try equal(readCalls.count, 2)
        try equal(store.state(for: "com.example.a"), .ready(appMenuTestTree("Second")), "background result replaces the snapshot")
        try equal(store.snapshot(for: "com.example.a")?.readAt, Date(timeIntervalSince1970: 1_010))

        store.requestRefresh(bundleID: "com.example.a", pid: 42)
        try equal(scheduler.pendingCount, 0, "fresh snapshot suppresses duplicate refreshes")
        clock = clock.addingTimeInterval(1.9)
        store.requestRefresh(bundleID: "com.example.a", pid: 42)
        try equal(scheduler.pendingCount, 0, "still within refreshInterval")
        clock = clock.addingTimeInterval(0.2)
        store.requestRefresh(bundleID: "com.example.a", pid: 42)
        try equal(scheduler.pendingCount, 1, "refresh allowed after refreshInterval")
    }),
    ("appMenu.storeRetriesUntilMenuAppearsThenPublishesUnavailable", {
        let scheduler = AppMenuTestScheduler()
        var reads = 0
        var logEvents: [String] = []
        var lastLoadedItems: Int?
        let tree = AppMenuReadResult(menus: appMenuTestTree("Late"), elements: [:])
        let store = AppMenuStore(
            configuration: AppMenuStoreConfiguration(refreshInterval: 2.0, launchRetryDelays: [0.35, 1.5, 4.0], readTimeout: 0.5),
            reader: { _, _ in
                reads += 1
                return reads == 1 ? nil : tree
            },
            presser: { _, _ in false },
            schedule: { delay, work in scheduler.schedule(delay, work) },
            isTrusted: { true },
            log: { event, fields in
                logEvents.append(event)
                if event == "app_menu_snapshot_loaded" {
                    lastLoadedItems = fields["items"] as? Int
                }
            }
        )
        store.prefetch(bundleID: "com.example.slow", pid: 77)
        try equal(scheduler.scheduledDelays, [0.35, 1.5, 4.0], "menu-install retries use the configured delays")
        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(reads, 1)
        try equal(store.state(for: "com.example.slow"), AppMenuState.unavailable, "failed first read publishes unavailable")
        try check(store.unavailableBundleIDs.contains("com.example.slow"), "unavailable set includes the app")
        try equal(logEvents.last, "app_menu_snapshot_failed")

        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(reads, 2)
        try equal(store.state(for: "com.example.slow"), .ready(appMenuTestTree("Late")))
        try check(!store.unavailableBundleIDs.contains("com.example.slow"), "successful retry clears unavailable")
        try equal(logEvents.last, "app_menu_snapshot_loaded")
        try equal(lastLoadedItems, 1)

        scheduler.drain()
        try equal(reads, 2, "final retry is skipped after a snapshot exists")
    }),
    ("appMenu.storeDropsLateResultsAndClearsOnForgetOrRevocation", {
        let scheduler = AppMenuTestScheduler()
        var storeRef: AppMenuStore?
        var reads = 0
        var forgetDuringRead = false
        let tree = AppMenuReadResult(menus: appMenuTestTree("Ghost"), elements: [:])
        let store = AppMenuStore(
            configuration: AppMenuStoreConfiguration(refreshInterval: 1.0, launchRetryDelays: [0], readTimeout: 0.4),
            reader: { _, _ in
                reads += 1
                if forgetDuringRead, let store = storeRef {
                    store.forget(bundleID: "com.example.late")
                }
                return tree
            },
            presser: { _, _ in false },
            schedule: { delay, work in scheduler.schedule(delay, work) },
            isTrusted: { true }
        )
        storeRef = store

        store.prefetch(bundleID: "com.example.gone", pid: 7)
        store.forget(bundleID: "com.example.gone")
        scheduler.drain()
        try equal(reads, 0, "forget invalidates the pending retry chain")

        forgetDuringRead = true
        store.prefetch(bundleID: "com.example.late", pid: 8)
        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(reads, 1, "the read did run")
        try equal(store.state(for: "com.example.late"), .loading, "result of a terminated app is discarded")
        try equal(store.snapshot(for: "com.example.late"), nil)

        forgetDuringRead = false
        store.prefetch(bundleID: "com.example.ok", pid: 9)
        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(store.state(for: "com.example.ok"), .ready(appMenuTestTree("Ghost")))
        store.invalidateAll()
        try equal(store.state(for: "com.example.ok"), .loading)
        try check(store.snapshots.isEmpty, "revocation clears published snapshots")
    }),
    ("appMenu.storePressesCachedElementAndFallsBackToFreshTree", {
        let scheduler = AppMenuTestScheduler()
        let cachedElement = AXUIElementCreateApplication(1)
        let freshElement = AXUIElementCreateApplication(2)
        var reads = 0
        var pressed: [AXUIElement] = []
        var logEvents: [String] = []
        let firstTree = AppMenuReadResult(
            menus: appMenuTestTree("File", nodeID: "0.1.0", leaf: "Do Thing"),
            elements: ["0.1.0": cachedElement]
        )
        let secondTree = AppMenuReadResult(
            menus: appMenuTestTree("File", nodeID: "0.9.4", leaf: "Do Thing"),
            elements: ["0.9.4": freshElement]
        )
        var nextResults: [AppMenuReadResult] = [firstTree, secondTree, secondTree]
        let store = AppMenuStore(
            configuration: AppMenuStoreConfiguration(refreshInterval: 0, launchRetryDelays: [0], readTimeout: 0.4),
            reader: { _, _ in
                reads += 1
                return nextResults.isEmpty ? nil : nextResults.removeFirst()
            },
            presser: { element, _ in
                pressed.append(element)
                return CFEqual(element, freshElement)
            },
            schedule: { delay, work in scheduler.schedule(delay, work) },
            isTrusted: { true },
            log: { event, _ in logEvents.append(event) }
        )
        store.prefetch(bundleID: "com.example.press", pid: 55)
        _ = scheduler.runNext()
        _ = scheduler.runNext()
        try equal(store.state(for: "com.example.press"), .ready(firstTree.menus))
        try equal(reads, 1)

        var completions: [Bool] = []
        store.press(bundleID: "com.example.press", nodeID: "0.1.0", expectedTitle: "Do Thing") { completions.append($0) }
        try equal(completions, [], "press is scheduled off the caller")
        _ = scheduler.runNext()
        try equal(completions, [true])
        try equal(reads, 2, "stale cached element triggers one fresh read")
        try equal(pressed.count, 2, "cached element first, then the fresh element")
        try check(CFEqual(pressed[0], cachedElement), "cached element was tried first")
        try check(CFEqual(pressed[1], freshElement), "fresh element was pressed")
        try equal(logEvents.last, "app_menu_pressed")
        try equal(store.state(for: "com.example.press"), .ready(secondTree.menus), "fresh tree updates the cache")

        let pressedBefore = pressed.count
        store.press(bundleID: "com.example.press", nodeID: "0.1.0", expectedTitle: "Missing Item") { completions.append($0) }
        _ = scheduler.runNext()
        try equal(completions, [true, false])
        try equal(pressed.count, pressedBefore)
        try equal(logEvents.last, "app_menu_press_failed")
        try equal(reads, 3)

        let secondMenus = secondTree.menus
        try equal(AppMenuStore.findLeaf(in: secondMenus, nodeID: "0.1.0", title: "Do Thing")?.id, "0.9.4")
        try equal(AppMenuStore.findLeaf(in: secondMenus, nodeID: "0.9.4", title: "Do Thing")?.id, "0.9.4")
        try equal(AppMenuStore.findLeaf(in: secondMenus, nodeID: "0", title: "File"), nil, "submenu titles are not items")
    })
]

let tests = coreTests + stateAndFullscreenTests + windowAndLocalizationTests + launchBounceTests + appMenuTests

// MARK: - Runner

let filter = CommandLine.arguments.dropFirst().first
var passed = 0
var failed = 0
var failedNames: [String] = []

for (name, body) in tests {
    if let filter, !name.contains(filter) { continue }
    do {
        try body()
        passed += 1
        print("PASS  \(name)")
    } catch {
        failed += 1
        failedNames.append(name)
        print("FAIL  \(name): \(error)")
    }
}

print("\n\(passed) passed, \(failed) failed")
if failed > 0 {
    print("Failed tests: \(failedNames.joined(separator: ", "))")
    exit(1)
}
exit(0)
