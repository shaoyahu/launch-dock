import Foundation

/// Resolves an application's display name for a specific LaunchDock UI language.
///
/// macOS apps localize their names in different places:
/// - `Contents/Resources/InfoPlist.loctable`: binary plist keyed by language tag (system apps on macOS 26+)
/// - `Contents/Resources/<lang>.lproj/InfoPlist.strings`: classic localization tables
/// The bundle's base `Info.plist` is the fallback when no localized entry exists.
public enum AppDisplayName {
    /// Localized display name for the bundle, or nil when no localized entry exists.
    public static func localizedName(forBundleAt url: URL, language: AppLanguage) -> String? {
        let resources = url.appendingPathComponent("Contents/Resources", isDirectory: true)
        if let name = localizedNameFromLoctable(in: resources, language: language) { return name }
        if let name = localizedNameFromLproj(in: resources, language: language) { return name }
        return nil
    }

    /// Base `Info.plist` display name, falling back to the bundle's file name.
    public static func baseName(forBundleAt url: URL, info: [String: Any]? = nil) -> String {
        let dictionary = info ?? Bundle(url: url)?.infoDictionary
        if let name = dictionary?["CFBundleDisplayName"] as? String, !name.isEmpty { return name }
        if let name = dictionary?["CFBundleName"] as? String, !name.isEmpty { return name }
        return url.deletingPathExtension().lastPathComponent
    }

    /// Localized name when available, otherwise the base display name.
    public static func resolvedName(forBundleAt url: URL, info: [String: Any]? = nil, language: AppLanguage) -> String {
        localizedName(forBundleAt: url, language: language) ?? baseName(forBundleAt: url, info: info)
    }

    /// Re-applies localized names to every app in the library whose bundle still exists on disk.
    /// Returns how many entries changed.
    @discardableResult
    public static func updateLibraryNames(_ library: inout AppLibrary, language: AppLanguage) -> Int {
        var changed = 0
        for (bundleID, var app) in library.apps {
            guard !app.path.isEmpty, FileManager.default.fileExists(atPath: app.path) else { continue }
            let name = resolvedName(forBundleAt: URL(fileURLWithPath: app.path), language: language)
            if name != app.name {
                app.name = name
                library.apps[bundleID] = app
                changed += 1
            }
        }
        return changed
    }

    // MARK: Localization sources

    private static func localizedNameFromLoctable(in resources: URL, language: AppLanguage) -> String? {
        let url = resources.appendingPathComponent("InfoPlist.loctable")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let table = plist as? [String: Any] else { return nil }
        let ranked = table.compactMap { key, value -> (Int, String, [String: Any])? in
            guard let rank = languageRank(of: key, for: language),
                  let entry = value as? [String: Any] else { return nil }
            return (rank, key, entry)
        }.sorted { lhs, rhs in
            lhs.0 != rhs.0 ? lhs.0 < rhs.0 : lhs.1 < rhs.1
        }
        for (_, _, entry) in ranked {
            if let name = displayName(in: entry) { return name }
        }
        return nil
    }

    private static func localizedNameFromLproj(in resources: URL, language: AppLanguage) -> String? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: resources.path) else { return nil }
        let ranked = entries.compactMap { entry -> (Int, String)? in
            guard entry.hasSuffix(".lproj") else { return nil }
            let tag = String(entry.dropLast(".lproj".count))
            guard let rank = languageRank(of: tag, for: language) else { return nil }
            return (rank, entry)
        }.sorted { lhs, rhs in
            lhs.0 != rhs.0 ? lhs.0 < rhs.0 : lhs.1 < rhs.1
        }
        for (_, entry) in ranked {
            let lprojURL = resources.appendingPathComponent(entry, isDirectory: true)
            guard let bundle = Bundle(url: lprojURL) else { continue }
            if let name = localizedString(in: bundle, key: "CFBundleDisplayName") { return name }
            if let name = localizedString(in: bundle, key: "CFBundleName") { return name }
        }
        return nil
    }

    private static func localizedString(in bundle: Bundle, key: String) -> String? {
        let value = bundle.localizedString(forKey: key, value: nil, table: "InfoPlist")
        guard !value.isEmpty, value != key else { return nil }
        return value
    }

    private static func displayName(in entry: [String: Any]) -> String? {
        if let name = entry["CFBundleDisplayName"] as? String, !name.isEmpty { return name }
        if let name = entry["CFBundleName"] as? String, !name.isEmpty { return name }
        return nil
    }

    /// Lower rank wins. Returns nil for tags that do not match the requested language.
    private static func languageRank(of tag: String, for language: AppLanguage) -> Int? {
        let normalized = tag.replacingOccurrences(of: "_", with: "-").lowercased()
        switch language {
        case .simplifiedChinese:
            if normalized == "zh-hans" { return 0 }
            if normalized == "zh-cn" || normalized == "zh-sg"
                || normalized == "zh-hans-cn" || normalized == "zh-hans-sg" { return 1 }
            if normalized.hasPrefix("zh-hans-") { return 2 }
            if normalized == "zh" { return 3 }
            return nil
        case .english:
            if normalized == "en" { return 0 }
            if normalized.hasPrefix("en-") { return 1 }
            if normalized == "english" { return 2 }
            return nil
        }
    }
}
