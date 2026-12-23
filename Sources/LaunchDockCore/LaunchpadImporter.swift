import Foundation
import Darwin
import SQLite3

public enum LaunchpadImportError: Error, Equatable, LocalizedError {
    case databaseNotFound
    case unreadable(String)
    case unsupportedSchema(String)
    case emptyLayout

    public var errorDescription: String? {
        switch self {
        case .databaseNotFound: return L10n.t(.importDatabaseNotFound)
        case .unreadable(let message): return L10n.t(.importUnreadable, message)
        case .unsupportedSchema(let message): return L10n.t(.importUnsupportedSchema, message)
        case .emptyLayout: return L10n.t(.importEmptyLayout)
        }
    }
}

/// Read-only importer for the legacy Launchpad SQLite database.
///
/// Schema observed on macOS 27.2.1 (upgrade installs):
/// - `items(rowid, uuid, flags, type, parent_id, ordering)`
///   - type 1: root page (uuid `ROOTPAGE`)
///   - type 2: folder (title in `groups`), its children live under a type 3 container page
///   - type 3: page (top-level pages have `parent_id = root`)
///   - type 4/5: app (title + bundleid in `apps`, keyed by `item_id = items.rowid`)
/// - `apps(item_id, title, bundleid, ...)`
/// - `groups(item_id, title, ...)`
///
/// The database is opened with `SQLITE_OPEN_READONLY` and never modified.
public struct LaunchpadImporter {
    public init() {}

    public static func defaultDatabaseURL() -> URL {
        var size = confstr(_CS_DARWIN_USER_DIR, nil, 0)
        if size == 0 { size = 1024 }
        var buffer = [CChar](repeating: 0, count: size + 2)
        _ = confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count)
        let dir = String(cString: buffer)
        return URL(fileURLWithPath: dir)
            .appendingPathComponent("com.apple.dock.launchpad", isDirectory: true)
            .appendingPathComponent("db", isDirectory: true)
            .appendingPathComponent("db")
    }

    public func importLibrary(from url: URL = LaunchpadImporter.defaultDatabaseURL()) throws -> AppLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw LaunchpadImportError.databaseNotFound
        }
        let reader: SQLiteReader
        do {
            reader = try SQLiteReader(url: url)
        } catch {
            throw LaunchpadImportError.unreadable(error.localizedDescription)
        }

        let itemColumns = reader.columns(of: "items")
        let appColumns = reader.columns(of: "apps")
        let requiredItemColumns: Set<String> = ["rowid", "uuid", "type", "parent_id", "ordering"]
        let requiredAppColumns: Set<String> = ["item_id", "title", "bundleid"]
        guard requiredItemColumns.isSubset(of: itemColumns), requiredAppColumns.isSubset(of: appColumns) else {
            throw LaunchpadImportError.unsupportedSchema(L10n.t(.importMissingTables))
        }
        let hasGroups = reader.tableExists("groups") && reader.columns(of: "groups").isSuperset(of: ["item_id", "title"])

        guard let rootRowID = findRootRowID(reader: reader) else {
            throw LaunchpadImportError.unsupportedSchema(L10n.t(.importRootPageMissing))
        }

        let pageRows = reader.rows(
            "SELECT rowid, COALESCE(uuid, ''), ordering FROM items WHERE type = 3 AND parent_id = ? ORDER BY ordering, rowid",
            binds: [.int(rootRowID)]
        )
        let topLevelPages = pageRows.compactMap { row -> (rowid: Int64, uuid: String)? in
            guard let rowid = row.int(0) else { return nil }
            let uuid = row.string(1) ?? ""
            let upper = uuid.uppercased()
            if upper.hasPrefix("HOLDINGPAGE") || upper.hasPrefix("ROOTPAGE") { return nil }
            return (rowid, uuid)
        }
        guard !topLevelPages.isEmpty else {
            throw LaunchpadImportError.emptyLayout
        }

        var apps: [String: AppItem] = [:]
        var folders: [UUID: AppFolder] = [:]
        var pages: [[LibraryNode]] = []
        var seenApps = Set<String>()

        func lookupApp(itemID: Int64) -> (title: String, bundleID: String)? {
            let rows = reader.rows("SELECT COALESCE(title, ''), COALESCE(bundleid, '') FROM apps WHERE item_id = ? LIMIT 1", binds: [.int(itemID)])
            guard let row = rows.first, let bundleID = row.string(1), !bundleID.isEmpty else { return nil }
            let title = row.string(0) ?? ""
            return (title.isEmpty ? bundleID : title, bundleID)
        }

        func registerApp(itemID: Int64) -> String? {
            guard let info = lookupApp(itemID: itemID) else { return nil }
            if apps[info.bundleID] == nil {
                apps[info.bundleID] = AppItem(
                    bundleID: info.bundleID,
                    name: info.title,
                    path: "",
                    isSystem: info.bundleID.hasPrefix("com.apple."),
                    isMissing: false
                )
            }
            return info.bundleID
        }

        func folderName(itemID: Int64, fallbackIndex: Int) -> String {
            if hasGroups {
                let rows = reader.rows("SELECT COALESCE(title, '') FROM groups WHERE item_id = ? LIMIT 1", binds: [.int(itemID)])
                if let title = rows.first?.string(0), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return title
                }
            }
            return L10n.t(.defaultFolderName, "\(fallbackIndex)")
        }

        for page in topLevelPages {
            let children = reader.rows(
                "SELECT rowid, type, COALESCE(uuid, ''), ordering FROM items WHERE parent_id = ? ORDER BY ordering, rowid",
                binds: [.int(page.rowid)]
            )
            var nodes: [LibraryNode] = []
            for child in children {
                guard let itemID = child.int(0), let type = child.int(1) else { continue }

                switch type {
                case 4, 5:
                    if let bundleID = registerApp(itemID: itemID), !seenApps.contains(bundleID) {
                        seenApps.insert(bundleID)
                        nodes.append(.app(bundleID))
                    }
                case 2:
                    // Folder: its apps live under a type-3 container page whose parent is this folder item.
                    let containers = reader.rows(
                        "SELECT rowid FROM items WHERE parent_id = ? AND type = 3 ORDER BY ordering, rowid LIMIT 1",
                        binds: [.int(itemID)]
                    )
                    guard let containerID = containers.first?.int(0) else { continue }
                    let childrenRows = reader.rows(
                        "SELECT rowid FROM items WHERE parent_id = ? AND type IN (4, 5) ORDER BY ordering, rowid",
                        binds: [.int(containerID)]
                    )
                    var folderApps: [String] = []
                    for childRow in childrenRows {
                        guard let appItemID = childRow.int(0), let bundleID = registerApp(itemID: appItemID) else { continue }
                        guard !seenApps.contains(bundleID), !folderApps.contains(bundleID) else { continue }
                        folderApps.append(bundleID)
                    }
                    guard !folderApps.isEmpty else { continue }
                    let folderID = UUID()
                    folders[folderID] = AppFolder(id: folderID, name: folderName(itemID: itemID, fallbackIndex: folders.count + 1), appIDs: folderApps)
                    for appID in folderApps { seenApps.insert(appID) }
                    nodes.append(.folder(folderID))
                default:
                    continue
                }
            }
            guard !nodes.isEmpty else { continue }
            // Split oversized legacy pages into pageCapacity chunks.
            var start = 0
            while start < nodes.count {
                let end = min(start + AppLibrary.pageCapacity, nodes.count)
                pages.append(Array(nodes[start..<end]))
                start = end
            }
        }

        guard !pages.isEmpty else {
            throw LaunchpadImportError.emptyLayout
        }

        var library = AppLibrary(apps: apps, folders: folders, pages: pages, hidden: [])
        LibraryOps.normalize(&library)
        return library
    }

    private func findRootRowID(reader: SQLiteReader) -> Int64? {
        let preferred = reader.rows("SELECT rowid FROM items WHERE uuid = 'ROOTPAGE' AND type = 1 ORDER BY rowid LIMIT 1")
        if let value = preferred.first?.int(0) { return value }
        let fallback = reader.rows("SELECT rowid FROM items WHERE type = 1 AND parent_id = 0 ORDER BY rowid LIMIT 1")
        return fallback.first?.int(0)
    }
}

// MARK: - Minimal read-only SQLite wrapper

private enum SQLBind {
    case int(Int64)
    case text(String)
    case null
}

private struct SQLRow {
    let values: [SQLValue]

    func int(_ index: Int) -> Int64? {
        guard index < values.count else { return nil }
        if case .int(let value) = values[index] { return value }
        return nil
    }

    func string(_ index: Int) -> String? {
        guard index < values.count else { return nil }
        if case .text(let value) = values[index] { return value }
        return nil
    }
}

private enum SQLValue {
    case int(Int64)
    case text(String)
    case null
}

private final class SQLiteReader {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard result == SQLITE_OK, handle != nil else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let handle { sqlite3_close(handle) }
            self.handle = nil
            throw LaunchpadImportError.unreadable(message)
        }
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    func tableExists(_ name: String) -> Bool {
        !rows("SELECT name FROM sqlite_master WHERE type IN ('table','view') AND name = ? LIMIT 1", binds: [.text(name)]).isEmpty
    }

    func columns(of table: String) -> Set<String> {
        Set(rows("PRAGMA table_info(\(table))").compactMap { $0.string(1) })
    }

    func rows(_ sql: String, binds: [SQLBind] = []) -> [SQLRow] {
        guard let handle else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            return []
        }
        defer { sqlite3_finalize(statement) }

        for (offset, bind) in binds.enumerated() {
            let index = Int32(offset + 1)
            switch bind {
            case .int(let value): sqlite3_bind_int64(statement, index, value)
            case .text(let value): sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .null: sqlite3_bind_null(statement, index)
            }
        }

        var results: [SQLRow] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                let count = Int(sqlite3_column_count(statement))
                var values: [SQLValue] = []
                values.reserveCapacity(count)
                for column in 0..<count {
                    switch sqlite3_column_type(statement, Int32(column)) {
                    case SQLITE_INTEGER:
                        values.append(.int(sqlite3_column_int64(statement, Int32(column))))
                    case SQLITE_TEXT:
                        if let text = sqlite3_column_text(statement, Int32(column)) {
                            values.append(.text(String(cString: text)))
                        } else {
                            values.append(.null)
                        }
                    default:
                        values.append(.null)
                    }
                }
                results.append(SQLRow(values: values))
            } else if step == SQLITE_DONE {
                break
            } else {
                break
            }
        }
        return results
    }
}
