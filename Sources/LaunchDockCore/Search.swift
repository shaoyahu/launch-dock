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

public enum LibrarySearch {
    public static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .lowercased()
    }

    public static func search(library: AppLibrary, query: String, limit: Int = 60) -> [LibrarySearchResult] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return [] }

        // Map each app to its folder (if any).
        var folderByApp: [String: AppFolder] = [:]
        for folder in library.folders.values {
            for appID in folder.appIDs { folderByApp[appID] = folder }
        }

        struct Scored {
            let result: LibrarySearchResult
            let rank: Int
            let name: String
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
        return Array(matches.prefix(limit)).map(\.result)
    }
}
