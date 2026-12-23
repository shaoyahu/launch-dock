import Foundation

/// Scans application directories for `.app` bundles. Pure Foundation (no NSWorkspace),
/// so it can be unit-tested against temporary directories.
public struct AppScanner {
    public static var defaultRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    public let roots: [URL]
    public let includeBackgroundApps: Bool

    public init(roots: [URL]? = nil, includeBackgroundApps: Bool = false) {
        self.roots = roots ?? Self.defaultRoots
        self.includeBackgroundApps = includeBackgroundApps
    }

    public func scan() -> [ScannedApp] {
        let fm = FileManager.default
        var seenBundleIDs = Set<String>()
        var seenPaths = Set<String>()
        var results: [ScannedApp] = []

        func consider(_ url: URL) {
            let standardized = url.standardizedFileURL
            let path = standardized.path
            guard !seenPaths.contains(path), standardized.pathExtension.lowercased() == "app" else { return }
            seenPaths.insert(path)

            guard let bundle = Bundle(url: standardized), let info = bundle.infoDictionary else { return }
            guard let bundleID = (info["CFBundleIdentifier"] as? String) ?? bundle.bundleIdentifier,
                  !bundleID.isEmpty,
                  !seenBundleIDs.contains(bundleID) else { return }

            if !includeBackgroundApps && Self.isBackground(info) { return }

            let displayName = (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? standardized.deletingPathExtension().lastPathComponent
            let isSystem = path.hasPrefix("/System/")
            seenBundleIDs.insert(bundleID)
            results.append(ScannedApp(bundleID: bundleID, name: displayName, path: path, isSystem: isSystem))
        }

        for root in roots {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    consider(entry)
                    continue
                }
                // One level of vendor / "Utilities" subdirectories.
                let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory == true else { continue }
                guard let children = try? fm.contentsOfDirectory(
                    at: entry,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for child in children where child.pathExtension.lowercased() == "app" {
                    consider(child)
                }
            }
        }

        return results.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.bundleID < rhs.bundleID
        }
    }

    /// True when the bundle on disk declares `LSUIElement` (menu bar / background app).
    public static func isBackgroundApp(atPath path: String) -> Bool {
        guard let bundle = Bundle(path: path), let info = bundle.infoDictionary else { return false }
        return isBackground(info)
    }

    private static func isBackground(_ info: [String: Any]) -> Bool {
        let element = info["LSUIElement"]
        return (element as? Bool) == true
            || (element as? NSNumber)?.boolValue == true
            || (element as? String) == "1"
    }
}
