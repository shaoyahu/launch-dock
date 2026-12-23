import Foundation

public enum ConfigLoadIssue: Equatable, Sendable {
    case none
    case corrupt(quarantinedFile: URL)
    case newerSchema(version: Int, preservedFile: URL)
}

public enum ConfigStoreError: Error, LocalizedError {
    case encodingFailed
    case replaceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return L10n.t(.configEncodeFailed)
        case .replaceFailed(let message): return L10n.t(.configSaveFailed, message)
        }
    }
}

/// JSON-file persistence with atomic writes, rolling backups, corruption quarantine,
/// and schema migration. References are normalized on every load and save.
public final class ConfigStore {
    public let directory: URL
    public let configURL: URL
    public let backupsDirectory: URL
    public let backupsToKeep: Int
    public private(set) var lastLoadIssue: ConfigLoadIssue = .none

    private let fileManager: FileManager
    private let timestampFormatter: DateFormatter

    public init(directory: URL, backupsToKeep: Int = 10, fileManager: FileManager = .default) {
        self.directory = directory
        self.configURL = directory.appendingPathComponent("config.json")
        self.backupsDirectory = directory.appendingPathComponent("backups", isDirectory: true)
        self.backupsToKeep = max(0, backupsToKeep)
        self.fileManager = fileManager

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        self.timestampFormatter = formatter
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LaunchDock", isDirectory: true)
    }

    // MARK: Load

    public func load(now: Date = Date()) -> ConfigDocument {
        lastLoadIssue = .none
        guard fileManager.fileExists(atPath: configURL.path) else {
            return ConfigDocument()
        }
        do {
            let data = try Data(contentsOf: configURL)
            let decoded = try decode(data, now: now)
            return ConfigValidator.normalized(decoded)
        } catch let issue as LoadFailure {
            switch issue.kind {
            case .corrupt:
                let quarantined = quarantineCorruptFile(now: now)
                lastLoadIssue = .corrupt(quarantinedFile: quarantined)
            case .newerSchema(let version):
                let preserved = preserveFile(prefix: "config.future", now: now)
                lastLoadIssue = .newerSchema(version: version, preservedFile: preserved)
            }
            return ConfigDocument()
        } catch {
            let quarantined = quarantineCorruptFile(now: now)
            lastLoadIssue = .corrupt(quarantinedFile: quarantined)
            return ConfigDocument()
        }
    }

    private struct LoadFailure: Error {
        enum Kind { case corrupt, newerSchema(Int) }
        let kind: Kind
    }

    private func decode(_ data: Data, now: Date) throws -> ConfigDocument {
        let decoder = JSONDecoder()
        let header: SchemaHeader
        do {
            header = try decoder.decode(SchemaHeader.self, from: data)
        } catch {
            throw LoadFailure(kind: .corrupt)
        }
        if header.schemaVersion > ConfigDocument.currentSchemaVersion {
            throw LoadFailure(kind: .newerSchema(header.schemaVersion))
        }
        var document: ConfigDocument
        do {
            document = try decoder.decode(ConfigDocument.self, from: data)
        } catch {
            throw LoadFailure(kind: .corrupt)
        }
        if document.schemaVersion < ConfigDocument.currentSchemaVersion {
            document = ConfigMigration.migrate(document)
        }
        return document
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    // MARK: Save

    public func save(_ document: ConfigDocument, now: Date = Date()) throws {
        let normalized = ConfigValidator.normalized(document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(normalized) else {
            throw ConfigStoreError.encodingFailed
        }

        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)

        if fileManager.fileExists(atPath: configURL.path) {
            try backupExistingConfig(now: now)
        }

        let tempURL = directory.appendingPathComponent("config.json.tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        do {
            if fileManager.fileExists(atPath: configURL.path) {
                _ = try fileManager.replaceItemAt(configURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: configURL)
            }
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw ConfigStoreError.replaceFailed(error.localizedDescription)
        }
        pruneBackups()
    }

    public func backupURLs() -> [URL] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: backupsDirectory.path) else { return [] }
        return names
            .filter { $0.hasPrefix("config-") && $0.hasSuffix(".json") }
            .sorted()
            .map { backupsDirectory.appendingPathComponent($0) }
    }

    private func backupExistingConfig(now: Date) throws {
        let stamp = timestampFormatter.string(from: now)
        var url = backupsDirectory.appendingPathComponent("config-\(stamp).json")
        var counter = 1
        while fileManager.fileExists(atPath: url.path) {
            url = backupsDirectory.appendingPathComponent("config-\(stamp)-\(counter).json")
            counter += 1
        }
        try fileManager.copyItem(at: configURL, to: url)
    }

    private func pruneBackups() {
        guard backupsToKeep >= 0 else { return }
        let urls = backupURLs()
        guard urls.count > backupsToKeep else { return }
        for url in urls.prefix(urls.count - backupsToKeep) {
            try? fileManager.removeItem(at: url)
        }
    }

    private func quarantineCorruptFile(now: Date) -> URL {
        let stamp = timestampFormatter.string(from: now)
        var url = directory.appendingPathComponent("config.corrupt-\(stamp).json")
        var counter = 1
        while fileManager.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("config.corrupt-\(stamp)-\(counter).json")
            counter += 1
        }
        do {
            try fileManager.moveItem(at: configURL, to: url)
        } catch {
            // Keep original in place if it cannot be moved; we still return a stable path for diagnostics.
        }
        return url
    }

    private func preserveFile(prefix: String, now: Date) -> URL {
        let stamp = timestampFormatter.string(from: now)
        var url = directory.appendingPathComponent("\(prefix)-\(stamp).json")
        var counter = 1
        while fileManager.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(prefix)-\(stamp)-\(counter).json")
            counter += 1
        }
        try? fileManager.copyItem(at: configURL, to: url)
        return url
    }
}

public enum ConfigMigration {
    /// Schema 0 → 1: same structural fields, only the version marker is stamped.
    /// Unknown keys were already ignored by Codable; missing keys fall back to defaults.
    public static func migrate(_ document: ConfigDocument) -> ConfigDocument {
        var doc = document
        if doc.schemaVersion < 1 {
            doc.schemaVersion = 1
        }
        return doc
    }
}
