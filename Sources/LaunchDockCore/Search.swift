import Foundation

public struct LibrarySearchResult: Equatable, Sendable {
    public var appID: String
    public var name: String
    public var folderID: UUID?
    public var folderName: String?

    public init(appID: String, name: String, folderID: UUID? = nil, folderName: String? = nil) {
        self.appID = appID
        self.name = name
        self.folderID = folderID
        self.folderName = folderName
    }
}

/// One tile in the Launchpad search results: a library app, or the built-in Trash entry.
public enum LibrarySearchEntry: Equatable, Sendable, Identifiable {
    case app(LibrarySearchResult)
    case trash(name: String)

    public var id: String {
        switch self {
        case .app(let result):
            return "app:\(result.appID)"
        case .trash:
            return "trash"
        }
    }
}

public enum LibrarySearch {
    public static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .lowercased()
    }

    public static func search(library: AppLibrary, query: String, limit: Int = 60) -> [LibrarySearchResult] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return [] }
        return scoredApps(library: library, normalizedQuery: normalizedQuery)
            .prefix(limit)
            .map(\.result)
    }

    /// Search results including the optional Trash entry. The Trash tile appears for its
    /// localized name and its cross-language aliases (the English and Simplified Chinese catalog
    /// names, plus "bin"), whether or not it is pinned; pinning it to a dock stays the user's choice.
    public static func searchEntries(
        library: AppLibrary,
        query: String,
        trashName: String,
        limit: Int = 60
    ) -> [LibrarySearchEntry] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return [] }

        struct Combined {
            let entry: LibrarySearchEntry
            let rank: Int
            let name: String
            let tieBreak: String
        }

        var combined: [Combined] = scoredApps(library: library, normalizedQuery: normalizedQuery).map {
            Combined(entry: .app($0.result), rank: $0.rank, name: $0.name, tieBreak: $0.result.appID)
        }
        if let trashRank = trashMatchRank(normalizedQuery: normalizedQuery, trashName: trashName) {
            combined.append(Combined(
                entry: .trash(name: trashName),
                rank: trashRank,
                name: trashName,
                tieBreak: "~trash"
            ))
        }
        combined.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.tieBreak < rhs.tieBreak
        }
        return Array(combined.prefix(limit)).map(\.entry)
    }

    private struct Scored {
        let result: LibrarySearchResult
        let rank: Int
        let name: String
    }

    private static func scoredApps(library: AppLibrary, normalizedQuery: String) -> [Scored] {
        // Map each app to its folder (if any).
        var folderByApp: [String: AppFolder] = [:]
        for folder in library.folders.values {
            for appID in folder.appIDs { folderByApp[appID] = folder }
        }

        var matches: [Scored] = []
        for (appID, app) in library.apps where !library.hidden.contains(appID) {
            let normalizedName = normalize(app.name)
            let normalizedID = normalize(app.bundleID)
            let rank: Int
            if normalizedName == normalizedQuery {
                rank = 0
            } else if normalizedName.hasPrefix(normalizedQuery) {
                rank = 1
            } else if normalizedName.contains(normalizedQuery) {
                rank = 2
            } else if normalizedID.contains(normalizedQuery) {
                rank = 3
            } else {
                continue
            }
            let folder = folderByApp[appID]
            matches.append(
                Scored(
                    result: LibrarySearchResult(
                        appID: appID,
                        name: app.name,
                        folderID: folder?.id,
                        folderName: folder?.name
                    ),
                    rank: rank,
                    name: app.name
                )
            )
        }

        matches.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.result.appID < rhs.result.appID
        }
        return matches
    }

    /// Lower is better; nil when the query does not name the Trash.
    private static func trashMatchRank(normalizedQuery: String, trashName: String) -> Int? {
        let normalizedName = normalize(trashName)
        if normalizedName == normalizedQuery { return 0 }
        if normalizedName.hasPrefix(normalizedQuery) { return 1 }
        if normalizedName.contains(normalizedQuery) { return 2 }
        // Cross-language aliases: typing the English name in Chinese UI (or the Chinese name
        // in English UI) still finds the Trash. Aliases only match by exact/prefix to avoid noise.
        let aliases = [
            L10n.template(.trash, in: .english),
            L10n.template(.trash, in: .simplifiedChinese),
            "bin"
        ]
        for alias in aliases {
            let normalizedAlias = normalize(alias)
            if normalizedAlias == normalizedQuery { return 0 }
            if normalizedAlias.hasPrefix(normalizedQuery) { return 1 }
        }
        return nil
    }
}
