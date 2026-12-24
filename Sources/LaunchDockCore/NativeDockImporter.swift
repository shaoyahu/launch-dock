import Foundation
import AppKit

/// One app pinned in the native macOS Dock (`com.apple.dock` → `persistent-apps`),
/// normalized for LaunchDock's bundle-ID-keyed library.
public struct NativeDockPinnedApp: Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let path: String

    public init(bundleID: String, name: String = "", path: String = "") {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
}

public enum NativeDockPinnedEntry: Equatable, Sendable {
    case app(NativeDockPinnedApp)
    case separator
}

/// Read-only snapshot of what the first-run importer can bring over from the native Dock.
public struct NativeDockSnapshot: Equatable, Sendable {
    public var pinned: [NativeDockPinnedEntry]
    /// Native `orientation` mapped to an edge; nil when absent or unrecognized.
    public var edge: Edge?
    /// Native `autohide`; nil when absent.
    public var autoHide: Bool?

    public init(pinned: [NativeDockPinnedEntry] = [], edge: Edge? = nil, autoHide: Bool? = nil) {
        self.pinned = pinned
        self.edge = edge
        self.autoHide = autoHide
    }

    public var appCount: Int {
        pinned.reduce(0) { count, entry in
            if case .app = entry { return count + 1 }
            return count
        }
    }
}

/// Parses the native Dock's pinned entries and basic layout without touching its preferences.
///
/// Real `persistent-apps` entries are plist dictionaries shaped like:
/// `{ "tile-type": "file-tile", "tile-data": { "bundle-identifier": "...", "file-label": "...",
///    "file-data": { "_CFURLString": "file:///Applications/X.app/" } } }`.
/// Duplicate bundle IDs (e.g. a copied `.app` with the same identifier) keep the first occurrence;
/// malformed entries and entries without a resolvable bundle ID are skipped.
public enum NativeDockImporter {
    public static func snapshot(fromDomain domain: [String: Any]) -> NativeDockSnapshot {
        var pinned: [NativeDockPinnedEntry] = []
        var seenBundleIDs = Set<String>()

        if let rawApps = domain["persistent-apps"] as? [Any] {
            for raw in rawApps {
                guard let dict = raw as? [String: Any] else { continue }
                let tileType = dict["tile-type"] as? String
                if tileType == "spacer-tile" || tileType == "small-spacer-tile" {
                    pinned.append(.separator)
                    continue
                }
                guard let tile = dict["tile-data"] as? [String: Any] else { continue }
                let fileData = tile["file-data"] as? [String: Any]
                let rawURL = (fileData?["_CFURLString"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let rawURLValue = rawURL.flatMap(fileURL(from:))
                // Some Dock tiles carry only an opaque bookmark (or a stale URL); resolve the
                // bookmark so the app path still points at the bundle on disk.
                let bookmarkURL = self.bookmarkURL(from: tile["book"] as? Data)
                let resolvedURL: URL?
                if let rawURLValue, !rawURLValue.path.isEmpty,
                   FileManager.default.fileExists(atPath: rawURLValue.path) {
                    resolvedURL = rawURLValue
                } else if let bookmarkURL, !bookmarkURL.path.isEmpty {
                    resolvedURL = bookmarkURL
                } else {
                    resolvedURL = rawURLValue
                }
                let path = resolvedURL?.path ?? ""

                var bundleID = (tile["bundle-identifier"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if bundleID.isEmpty, let resolvedURL, let resolved = Bundle(url: resolvedURL)?.bundleIdentifier {
                    bundleID = resolved
                }
                guard !bundleID.isEmpty, !seenBundleIDs.contains(bundleID) else { continue }
                // Apple's system launcher ("Apps") is not imported: LaunchDock is its own launcher.
                guard !SystemApps.isNativeLauncher(bundleID) else { continue }
                seenBundleIDs.insert(bundleID)

                let label = (tile["file-label"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let fallbackName = path.isEmpty
                    ? bundleID
                    : URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                pinned.append(.app(NativeDockPinnedApp(
                    bundleID: bundleID,
                    name: label.isEmpty ? fallbackName : label,
                    path: path
                )))
            }
        }

        let orientation = (domain["orientation"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let edge = orientation.flatMap { Edge(rawValue: $0) }
        var autoHide: Bool?
        if let value = domain["autohide"] as? Bool {
            autoHide = value
        } else if let value = domain["autohide"] as? NSNumber {
            autoHide = value.boolValue
        }
        return NativeDockSnapshot(pinned: pinned, edge: edge, autoHide: autoHide)
    }

    private static func fileURL(from raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") {
            return URL(fileURLWithPath: raw)
        }
        guard let url = URL(string: raw), url.isFileURL else { return nil }
        return url
    }

    private static func bookmarkURL(from data: Data?) -> URL? {
        guard let data, !data.isEmpty else { return nil }
        var isStale = false
        return try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }
}

public struct NativeDockImportResult: Equatable, Sendable {
    public var displayUUID: String
    public var dockID: UUID
    /// Apps appended to the dock's pinned list, in native order.
    public var importedAppIDs: [String]
    /// Apps that were not in LaunchDock's library yet and were added so they could be pinned.
    public var addedLibraryAppIDs: [String]
    /// Native apps already pinned in the target dock; left untouched.
    public var skippedDuplicateAppIDs: [String]
    public var separatorCount: Int
    /// The edge actually applied (nil when the snapshot had none or another dock owns it).
    public var appliedEdge: Edge?
    /// The auto-hide value actually applied (nil when the snapshot had none).
    public var appliedAutoHide: Bool?
}

/// Applies a native Dock snapshot to one LaunchDock dock on first run.
public enum NativeDockMigration {
    /// - Adds missing apps to the library (keeping existing library entries untouched),
    /// - Appends native pinned apps/spacers in their original order, keeping existing pins
    ///   (such as the Launchpad launcher) at the front and skipping apps already pinned,
    /// - Syncs edge and auto-hide when present and the target edge is free.
    ///
    /// Returns nil when the target display/dock no longer exists.
    @discardableResult
    public static func apply(
        _ snapshot: NativeDockSnapshot,
        to document: inout ConfigDocument,
        displayUUID: String,
        dockID: UUID,
        language: AppLanguage
    ) -> NativeDockImportResult? {
        guard var profile = document.displays[displayUUID],
              let dockIndex = profile.docks.firstIndex(where: { $0.id == dockID }) else {
            return nil
        }
        var dock = profile.docks[dockIndex]
        var result = NativeDockImportResult(
            displayUUID: displayUUID,
            dockID: dockID,
            importedAppIDs: [],
            addedLibraryAppIDs: [],
            skippedDuplicateAppIDs: [],
            separatorCount: 0,
            appliedEdge: nil,
            appliedAutoHide: nil
        )

        for entry in snapshot.pinned {
            switch entry {
            case .separator:
                dock.pinned.append(.separator)
                result.separatorCount += 1
            case .app(let app):
                guard !SystemApps.isNativeLauncher(app.bundleID) else { continue }
                if document.library.apps[app.bundleID] == nil {
                    let path = installedPath(preferred: app.path, bundleID: app.bundleID)
                    let name: String
                    if let path {
                        name = AppDisplayName.resolvedName(
                            forBundleAt: URL(fileURLWithPath: path),
                            language: language
                        )
                    } else {
                        name = app.name.isEmpty ? app.bundleID : app.name
                    }
                    let resolvedPath = path ?? app.path
                    document.library.apps[app.bundleID] = AppItem(
                        bundleID: app.bundleID,
                        name: name,
                        path: resolvedPath,
                        isSystem: app.bundleID.hasPrefix("com.apple.") || resolvedPath.hasPrefix("/System/"),
                        isMissing: path == nil
                    )
                    result.addedLibraryAppIDs.append(app.bundleID)
                } else if var existing = document.library.apps[app.bundleID], existing.isMissing,
                          let path = installedPath(preferred: app.path, bundleID: app.bundleID) {
                    // Heal a stale missing entry when the native Dock still resolves to an app on disk.
                    existing.path = path
                    existing.isMissing = false
                    if existing.name.isEmpty {
                        existing.name = AppDisplayName.resolvedName(
                            forBundleAt: URL(fileURLWithPath: path),
                            language: language
                        )
                    }
                    document.library.apps[app.bundleID] = existing
                }
                if dock.pinned.contains(.app(app.bundleID)) {
                    result.skippedDuplicateAppIDs.append(app.bundleID)
                } else {
                    dock.pinned.append(.app(app.bundleID))
                    result.importedAppIDs.append(app.bundleID)
                }
            }
        }

        if let edge = snapshot.edge {
            let occupied = profile.docks.contains { $0.id != dockID && $0.edge == edge }
            if !occupied {
                dock.edge = edge
                result.appliedEdge = edge
            }
        }
        if let autoHide = snapshot.autoHide {
            dock.behavior.autoHide = autoHide
            result.appliedAutoHide = autoHide
        }

        profile.docks[dockIndex] = dock
        document.displays[displayUUID] = profile
        return result
    }

    /// An install path that currently exists on disk: the snapshot path when valid, otherwise
    /// LaunchServices' resolution for the bundle identifier (handles stale or empty Dock URLs).
    private static func installedPath(preferred: String, bundleID: String) -> String? {
        if !preferred.isEmpty, FileManager.default.fileExists(atPath: preferred) { return preferred }
        if let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let path = resolved.path
            if !path.isEmpty, FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }
}
