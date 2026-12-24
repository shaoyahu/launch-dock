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

    /// System bundles that live outside every scanned root folder. Finder sits in
    /// `/System/Library/CoreServices`; adding that whole folder as a root would flood the library
    /// with internal helpers, so only Finder is listed explicitly.
    public static var defaultSystemBundles: [URL] {
        [SystemApps.finderBundleURL]
    }

    public let roots: [URL]
    public let systemBundles: [URL]
    public let includeBackgroundApps: Bool
    public let language: AppLanguage

    public init(
        roots: [URL]? = nil,
        systemBundles: [URL] = AppScanner.defaultSystemBundles,
        includeBackgroundApps: Bool = false,
        language: AppLanguage = .english
    ) {
        self.roots = roots ?? Self.defaultRoots
        self.systemBundles = systemBundles
        self.includeBackgroundApps = includeBackgroundApps
        self.language = language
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
            guard !SystemApps.excludedLibraryBundleIDs.contains(bundleID) else { return }

            if !includeBackgroundApps && Self.isBackground(info) { return }

            let displayName = AppDisplayName.resolvedName(forBundleAt: standardized, info: info, language: language)
            let isSystem = path.hasPrefix("/System/")
            seenBundleIDs.insert(bundleID)
            results.append(ScannedApp(bundleID: bundleID, name: displayName, path: path, isSystem: isSystem))
        }

        for bundleURL in systemBundles {
            consider(bundleURL)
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
