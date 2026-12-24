import Foundation
import AppKit

public struct ScannedApp: Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var path: String
    public var isSystem: Bool

    public init(bundleID: String, name: String, path: String, isSystem: Bool) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.isSystem = isSystem
    }
}

public struct LibraryMergeResult: Equatable, Sendable {
    public var added: [String]
    public var updated: Int
    public var newlyMissing: [String]
}

public enum AppLocation: Equatable, Sendable {
    case page(page: Int, index: Int)
    case folder(folderID: UUID, index: Int)
    case none
}

/// Pure library mutations shared by the UI, the scanner and tests.
public enum LibraryOps {

    // MARK: Normalize

    public static func normalize(_ library: inout AppLibrary) {
        library.hidden = library.hidden.filter { library.apps[$0] != nil }
        var seenTopPins = Set<String>()
        library.pinnedTopApps = library.pinnedTopApps.filter { appID in
            guard library.apps[appID] != nil, !library.hidden.contains(appID), !seenTopPins.contains(appID) else {
                return false
            }
            seenTopPins.insert(appID)
            return true
        }

        var seenApps = Set<String>()
        var keptFolders = Set<UUID>()
        var newPages: [[LibraryNode]] = []

        for page in library.pages {
            var nextPage: [LibraryNode] = []
            for node in page {
                switch node {
                case .app(let appID):
                    guard library.apps[appID] != nil, !library.hidden.contains(appID), !seenApps.contains(appID) else { continue }
                    seenApps.insert(appID)
                    nextPage.append(.app(appID))
                case .folder(let folderID):
                    guard let folder = library.folders[folderID], !keptFolders.contains(folderID) else { continue }
                    var validApps: [String] = []
                    for appID in folder.appIDs {
                        guard library.apps[appID] != nil, !library.hidden.contains(appID), !seenApps.contains(appID) else { continue }
                        seenApps.insert(appID)
                        validApps.append(appID)
                    }
                    guard !validApps.isEmpty else { continue }
                    library.folders[folderID]?.appIDs = validApps
                    if let icon = library.folders[folderID]?.icon {
                        library.folders[folderID]?.icon = icon.sanitized()
                    }
                    keptFolders.insert(folderID)
                    nextPage.append(.folder(folderID))
                }
            }
            newPages.append(nextPage)
        }

        // Drop folders that are no longer referenced or became empty.
        for folderID in Array(library.folders.keys) where !keptFolders.contains(folderID) {
            library.folders.removeValue(forKey: folderID)
        }

        // Remove empty pages, but always keep one page.
        newPages = newPages.filter { !$0.isEmpty }
        if newPages.isEmpty { newPages = [[]] }

        // Any non-hidden app not referenced anywhere is appended to the last page.
        let unreferenced = library.apps.keys
            .filter { !seenApps.contains($0) && !library.hidden.contains($0) }
            .sorted()
        library.pages = newPages
        for appID in unreferenced {
            appendToPages(appID: appID, in: &library)
        }

        // Page splitting/merging is done by `reflowPages(capacity:)` using the real launchpad
        // grid capacity (which differs between desktop and fullscreen panels); normalize must not
        // hard-split pages back to a fixed capacity.
        if library.pages.isEmpty { library.pages = [[]] }
    }

    /// Re-packs all pages (flattened in page order) to at most `capacity` nodes per page.
    /// Used when the launchpad grid geometry is known so pages fill the visible grid instead of
    /// leaving large empty areas. Returns true when the page layout actually changed.
    @discardableResult
    public static func reflowPages(_ library: inout AppLibrary, capacity: Int) -> Bool {
        let cap = max(1, capacity)
        let flat = library.pages.flatMap { $0 }
        var packed: [[LibraryNode]] = []
        if flat.isEmpty {
            packed = [[]]
        } else {
            var start = 0
            while start < flat.count {
                let end = min(start + cap, flat.count)
                packed.append(Array(flat[start..<end]))
                start = end
            }
        }
        guard packed != library.pages else { return false }
        library.pages = packed
        return true
    }

    private static func appendToPages(appID: String, in library: inout AppLibrary) {
        if library.pages.isEmpty { library.pages = [[]] }
        if library.pages[library.pages.count - 1].count >= AppLibrary.pageCapacity {
            library.pages.append([])
        }
        library.pages[library.pages.count - 1].append(.app(appID))
    }

    /// Flattens all stored pages into one reading-order sequence for the vertical scroll grid.
    public static func flattenedNodes(in library: AppLibrary) -> [FlatLibraryNode] {
        var result: [FlatLibraryNode] = []
        for (pageIndex, page) in library.pages.enumerated() {
            for node in page {
                result.append(FlatLibraryNode(node: node, pageIndex: pageIndex))
            }
        }
        return result
    }

    // MARK: Removal

    /// Removes an app from the library: index entry, folder memberships, pages, and hidden set.
    public static func removeApp(_ appID: String, from library: inout AppLibrary) {
        library.apps.removeValue(forKey: appID)
        for folderID in library.folders.keys {
            library.folders[folderID]?.appIDs.removeAll { $0 == appID }
        }
        for pageIndex in library.pages.indices {
            library.pages[pageIndex].removeAll { $0 == .app(appID) }
        }
        library.hidden.remove(appID)
        library.pinnedTopApps.removeAll { $0 == appID }
    }

    /// Removes library entries whose bundle still exists on disk as an `LSUIElement` background app.
    /// Run after a scan that excluded background apps so they leave the library instead of
    /// lingering as "missing". Apps that are genuinely gone from disk are left untouched.
    @discardableResult
    public static func removeBackgroundAppsFromLibrary(_ library: inout AppLibrary) -> [String] {
        let backgroundIDs = library.apps.values
            .filter { app in
                !app.path.isEmpty
                    && FileManager.default.fileExists(atPath: app.path)
                    && AppScanner.isBackgroundApp(atPath: app.path)
            }
            .map(\.bundleID)
            .sorted()
        for appID in backgroundIDs {
            removeApp(appID, from: &library)
        }
        return backgroundIDs
    }

    // MARK: Scanner merge

    @discardableResult
    public static func merge(scanned: [ScannedApp], into library: inout AppLibrary) -> LibraryMergeResult {
        var seen = Set<String>()
        var deduped: [ScannedApp] = []
        for item in scanned where !item.bundleID.isEmpty && !seen.contains(item.bundleID) {
            seen.insert(item.bundleID)
            deduped.append(item)
        }

        var added: [String] = []
        var updated = 0
        for item in deduped {
            if var existing = library.apps[item.bundleID] {
                existing.name = item.name
                existing.path = item.path
                existing.isSystem = item.isSystem
                existing.isMissing = false
                library.apps[item.bundleID] = existing
                updated += 1
            } else {
                library.apps[item.bundleID] = AppItem(
                    bundleID: item.bundleID,
                    name: item.name,
                    path: item.path,
                    isSystem: item.isSystem,
                    isMissing: false
                )
                appendToPages(appID: item.bundleID, in: &library)
                added.append(item.bundleID)
            }
        }

        var newlyMissing: [String] = []
        for (bundleID, var item) in library.apps where !seen.contains(bundleID) {
            // A scan only covers its fixed roots. An app that is still on disk at its recorded
            // path (for example a native-Dock import from a folder the scanner does not cover)
            // is not missing merely because this scan did not return it.
            let presentOnDisk = !item.path.isEmpty
                && FileManager.default.fileExists(atPath: item.path)
            if presentOnDisk {
                if item.isMissing {
                    item.isMissing = false
                    library.apps[bundleID] = item
                }
                continue
            }
            // LaunchServices is the system's own app registry across OS versions and locations;
            // when it resolves the bundle to an installed app, use that path instead of calling
            // the app missing just because the directory walk did not see it.
            if let resolvedPath = launchServicesPath(for: bundleID) {
                item.path = resolvedPath
                item.isMissing = false
                library.apps[bundleID] = item
                continue
            }
            if !item.isMissing {
                item.isMissing = true
                library.apps[bundleID] = item
                newlyMissing.append(bundleID)
            }
        }

        normalize(&library)
        return LibraryMergeResult(added: added, updated: updated, newlyMissing: newlyMissing)
    }

    /// Installed path known to LaunchServices for a bundle ID, or nil when unknown / not on disk.
    private static func launchServicesPath(for bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let path = url.path
        return !path.isEmpty && FileManager.default.fileExists(atPath: path) ? path : nil
    }

    // MARK: Location

    public static func locate(_ appID: String, in library: AppLibrary) -> AppLocation {
        for (pageIndex, page) in library.pages.enumerated() {
            for (index, node) in page.enumerated() where node == .app(appID) {
                return .page(page: pageIndex, index: index)
            }
        }
        let sortedFolderIDs = library.folders.keys.sorted { $0.uuidString < $1.uuidString }
        for folderID in sortedFolderIDs {
            guard let folder = library.folders[folderID] else { continue }
            if let index = folder.appIDs.firstIndex(of: appID) {
                return .folder(folderID: folderID, index: index)
            }
        }
        return .none
    }

    public static func locateNode(_ node: LibraryNode, in library: AppLibrary) -> AppLocation {
        for (pageIndex, page) in library.pages.enumerated() {
            if let index = page.firstIndex(of: node) {
                return .page(page: pageIndex, index: index)
            }
        }
        return .none
    }

    private static func pageContainingFolder(_ folderID: UUID, in library: AppLibrary) -> Int? {
        for (pageIndex, page) in library.pages.enumerated() {
            if page.contains(.folder(folderID)) { return pageIndex }
        }
        return nil
    }

    private static func removeAppFromAllLocations(_ appID: String, in library: inout AppLibrary) {
        let before = library.pages
        _ = before
        for pageIndex in library.pages.indices {
            library.pages[pageIndex].removeAll { $0 == .app(appID) }
        }
        for folderID in Array(library.folders.keys) {
            library.folders[folderID]?.appIDs.removeAll { $0 == appID }
        }
    }

    private static func cleanupEmptyFolders(_ library: inout AppLibrary) {
        let emptyIDs = Set(library.folders.filter { $0.value.appIDs.isEmpty }.map(\.key))
        guard !emptyIDs.isEmpty else { return }
        for id in emptyIDs { library.folders.removeValue(forKey: id) }
        for pageIndex in library.pages.indices {
            library.pages[pageIndex].removeAll { node in
                if case .folder(let id) = node, emptyIDs.contains(id) { return true }
                return false
            }
        }
    }

    private static func removeFolderNodes(_ folderID: UUID, in library: inout AppLibrary) {
        for pageIndex in library.pages.indices {
            library.pages[pageIndex].removeAll { $0 == .folder(folderID) }
        }
    }

    private static func nextFolderName(in library: AppLibrary) -> String {
        let names = Set(library.folders.values.map(\.name))
        var index = library.folders.count + 1
        while names.contains(L10n.t(.defaultFolderName, "\(index)")) { index += 1 }
        return L10n.t(.defaultFolderName, "\(index)")
    }

    private static func dropEmptyPages(_ library: inout AppLibrary) {
        let nonEmpty = library.pages.filter { !$0.isEmpty }
        library.pages = nonEmpty.isEmpty ? [[]] : nonEmpty
    }

    // MARK: Folder operations

    /// Drops `appID` onto `targetAppID`. If the target sits inside a folder the app is added
    /// to that folder; otherwise a new folder is created at the target's position.
    @discardableResult
    public static func combineApp(appID: String, with targetAppID: String, in library: inout AppLibrary) -> UUID? {
        guard appID != targetAppID,
              library.apps[appID] != nil,
              library.apps[targetAppID] != nil else { return nil }

        if case .folder(let targetFolderID, _) = locate(targetAppID, in: library) {
            if case .folder(let sourceFolderID, _) = locate(appID, in: library), sourceFolderID == targetFolderID {
                return targetFolderID
            }
            return addApp(appID, toFolder: targetFolderID, in: &library) ? targetFolderID : nil
        }

        guard case .page = locate(targetAppID, in: library) else { return nil }
        removeAppFromAllLocations(appID, in: &library)
        cleanupEmptyFolders(&library)

        guard case .page(let targetPage, let targetIndex) = locate(targetAppID, in: library) else { return nil }
        let folderID = UUID()
        library.folders[folderID] = AppFolder(
            id: folderID,
            name: nextFolderName(in: library),
            appIDs: [targetAppID, appID]
        )
        library.pages[targetPage][targetIndex] = .folder(folderID)
        return folderID
    }

    @discardableResult
    public static func addApp(_ appID: String, toFolder folderID: UUID, at index: Int? = nil, in library: inout AppLibrary) -> Bool {
        guard library.apps[appID] != nil, library.folders[folderID] != nil else { return false }
        if case .folder(let existingFolderID, _) = locate(appID, in: library), existingFolderID == folderID {
            return true
        }
        removeAppFromAllLocations(appID, in: &library)
        cleanupEmptyFolders(&library)
        guard library.folders[folderID] != nil else { return false }
        if let index {
            let clamped = min(max(index, 0), library.folders[folderID]?.appIDs.count ?? 0)
            library.folders[folderID]?.appIDs.insert(appID, at: clamped)
        } else {
            library.folders[folderID]?.appIDs.append(appID)
        }
        return true
    }

    /// Moves an app out of a folder back to the page where the folder lives (or the last page).
    @discardableResult
    public static func removeAppFromFolder(
        appID: String,
        folderID: UUID,
        toPage: Int? = nil,
        index: Int? = nil,
        in library: inout AppLibrary
    ) -> Bool {
        guard let folder = library.folders[folderID],
              let position = folder.appIDs.firstIndex(of: appID) else { return false }
        let folderPage = pageContainingFolder(folderID, in: library)
        var updated = folder
        updated.appIDs.remove(at: position)
        if updated.appIDs.isEmpty {
            library.folders.removeValue(forKey: folderID)
            removeFolderNodes(folderID, in: &library)
        } else {
            library.folders[folderID] = updated
        }

        if library.pages.isEmpty { library.pages = [[]] }
        let targetPage = min(max(toPage ?? folderPage ?? (library.pages.count - 1), 0), library.pages.count - 1)
        let insertIndex = min(max(index ?? library.pages[targetPage].count, 0), library.pages[targetPage].count)
        library.pages[targetPage].insert(.app(appID), at: insertIndex)
        dropEmptyPages(&library)
        return true
    }

    /// Replaces a folder node with its apps inside the page and deletes the folder.
    @discardableResult
    public static func dissolveFolder(_ folderID: UUID, in library: inout AppLibrary) -> Bool {
        guard let folder = library.folders[folderID] else { return false }
        let apps = folder.appIDs.filter { library.apps[$0] != nil }
        if let pageIndex = pageContainingFolder(folderID, in: library),
           let nodeIndex = library.pages[pageIndex].firstIndex(of: .folder(folderID)) {
            library.pages[pageIndex].remove(at: nodeIndex)
            let nodes = apps.map { LibraryNode.app($0) }
            library.pages[pageIndex].insert(contentsOf: nodes, at: nodeIndex)
        } else {
            if library.pages.isEmpty { library.pages = [[]] }
            library.pages[library.pages.count - 1].append(contentsOf: apps.map { LibraryNode.app($0) })
        }
        library.folders.removeValue(forKey: folderID)
        dropEmptyPages(&library)
        return true
    }

    @discardableResult
    public static func renameFolder(_ folderID: UUID, to name: String, in library: inout AppLibrary) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let folder = library.folders[folderID] else { return false }
        guard folder.name != trimmed else { return false }
        library.folders[folderID]?.name = trimmed
        return true
    }

    /// Sets (or clears, with `nil`) a folder's custom icon. Returns true only when the stored
    /// icon actually changed. Icons that cannot be rendered are rejected.
    @discardableResult
    public static func setFolderIcon(_ icon: FolderIcon?, for folderID: UUID, in library: inout AppLibrary) -> Bool {
        guard let folder = library.folders[folderID] else { return false }
        let next: FolderIcon?
        if let icon {
            guard let clean = icon.sanitized() else { return false }
            next = clean
        } else {
            next = nil
        }
        guard folder.icon != next else { return false }
        library.folders[folderID]?.icon = next
        return true
    }

    // MARK: Reordering and moving

    /// Moves a top-level node before or after another top-level node (possibly on another page).
    @discardableResult
    public static func moveTopLevelNode(
        _ node: LibraryNode,
        beforeOrAfter target: LibraryNode,
        after: Bool,
        in library: inout AppLibrary
    ) -> Bool {
        guard node != target,
              case .page(let sourcePage, let sourceIndex) = locateNode(node, in: library),
              case .page = locateNode(target, in: library) else { return false }

        library.pages[sourcePage].remove(at: sourceIndex)
        guard case .page(let targetPage, let targetIndex) = locateNode(target, in: library) else { return false }
        let insertIndex = min(max(targetIndex + (after ? 1 : 0), 0), library.pages[targetPage].count)
        library.pages[targetPage].insert(node, at: insertIndex)
        dropEmptyPages(&library)
        return true
    }

    /// Moves a top-level node (or an app out of a folder) to a flattened reading-order insertion
    /// boundary. Boundary `k` means "before flattenedNodes[k]"; `k >= count` appends to the end.
    /// Returns false for no-op moves (dropping right before or after the item itself).
    @discardableResult
    public static func moveNodeToFlatIndex(
        _ node: LibraryNode,
        flatIndex: Int,
        in library: inout AppLibrary
    ) -> Bool {
        let flat = flattenedNodes(in: library)
        let boundary = min(max(flatIndex, 0), flat.count)

        let sourceIndex: Int?
        switch node {
        case .app(let appID):
            guard library.apps[appID] != nil else { return false }
            sourceIndex = flat.firstIndex { $0.node == .app(appID) }
        case .folder(let folderID):
            guard library.folders[folderID] != nil else { return false }
            sourceIndex = flat.firstIndex { $0.node == .folder(folderID) }
        }
        if let sourceIndex {
            if boundary == sourceIndex || boundary == sourceIndex + 1 { return false }
        }

        // Detach from the current location without removing empty folders/pages yet, so the
        // reading-order boundary still maps to a stable top-level anchor while inserting.
        switch node {
        case .app(let appID):
            for pageIndex in library.pages.indices {
                library.pages[pageIndex].removeAll { $0 == .app(appID) }
            }
            for folderID in Array(library.folders.keys) {
                library.folders[folderID]?.appIDs.removeAll { $0 == appID }
            }
        case .folder(let folderID):
            removeFolderNodes(folderID, in: &library)
        }

        let remaining = flattenedNodes(in: library)
        let adjusted: Int
        if let sourceIndex, sourceIndex < boundary {
            adjusted = boundary - 1
        } else {
            adjusted = boundary
        }
        let clamped = min(max(adjusted, 0), remaining.count)

        let targetPage: Int
        let targetIndex: Int
        if clamped < remaining.count {
            guard case .page(let page, let index) = locateNode(remaining[clamped].node, in: library) else {
                return false
            }
            targetPage = page
            targetIndex = index
        } else {
            if library.pages.isEmpty { library.pages = [[]] }
            targetPage = library.pages.count - 1
            targetIndex = library.pages[targetPage].count
        }
        library.pages[targetPage].insert(node, at: targetIndex)
        cleanupEmptyFolders(&library)
        dropEmptyPages(&library)
        return true
    }

    /// Moves an app (from anywhere) to a specific page/index as a top-level node.
    @discardableResult
    public static func moveApp(_ appID: String, toPage page: Int, index: Int? = nil, in library: inout AppLibrary) -> Bool {
        guard library.apps[appID] != nil else { return false }
        removeAppFromAllLocations(appID, in: &library)
        cleanupEmptyFolders(&library)
        if library.pages.isEmpty { library.pages = [[]] }
        let targetPage = min(max(page, 0), library.pages.count - 1)
        let insertIndex = min(max(index ?? library.pages[targetPage].count, 0), library.pages[targetPage].count)
        library.pages[targetPage].insert(.app(appID), at: insertIndex)
        dropEmptyPages(&library)
        return true
    }

    @discardableResult
    public static func moveNode(_ node: LibraryNode, toPage page: Int, index: Int? = nil, in library: inout AppLibrary) -> Bool {
        if let appID = node.appID {
            return moveApp(appID, toPage: page, index: index, in: &library)
        }
        guard case .page = locateNode(node, in: library) else { return false }
        guard case .page(let sourcePage, let sourceIndex) = locateNode(node, in: library) else { return false }
        library.pages[sourcePage].remove(at: sourceIndex)
        if library.pages.isEmpty { library.pages = [[]] }
        let targetPage = min(max(page, 0), library.pages.count - 1)
        let insertIndex = min(max(index ?? library.pages[targetPage].count, 0), library.pages[targetPage].count)
        library.pages[targetPage].insert(node, at: insertIndex)
        dropEmptyPages(&library)
        return true
    }

    // MARK: Launchpad top pinned apps

    /// Pins an app to the fixed top area of the Launchpad panel. Returns false when the app is
    /// missing/hidden or already pinned.
    @discardableResult
    public static func pinTopApp(_ appID: String, in library: inout AppLibrary) -> Bool {
        guard library.apps[appID] != nil, !library.hidden.contains(appID) else { return false }
        guard !library.pinnedTopApps.contains(appID) else { return false }
        library.pinnedTopApps.append(appID)
        return true
    }

    @discardableResult
    public static func unpinTopApp(_ appID: String, in library: inout AppLibrary) -> Bool {
        guard let index = library.pinnedTopApps.firstIndex(of: appID) else { return false }
        library.pinnedTopApps.remove(at: index)
        return true
    }

    /// Inserts (or moves) an app at an insertion boundary in the top pinned list. Boundary
    /// `index` inserts before the item currently at `index`; `index >= count` appends.
    @discardableResult
    public static func insertTopApp(_ appID: String, at index: Int, in library: inout AppLibrary) -> Bool {
        guard library.apps[appID] != nil, !library.hidden.contains(appID) else { return false }
        let before = library.pinnedTopApps
        var list = before
        let existing = list.firstIndex(of: appID)
        if let existing {
            list.remove(at: existing)
        }
        var target = index
        if let existing, existing < index {
            target -= 1
        }
        target = min(max(target, 0), list.count)
        list.insert(appID, at: target)
        guard list != before else { return false }
        library.pinnedTopApps = list
        return true
    }

    /// Moves a pinned top app so it occupies `target`'s old slot (same rules as pinned strip drag).
    @discardableResult
    public static func moveTopApp(from source: Int, to target: Int, in library: inout AppLibrary) -> Bool {
        guard library.pinnedTopApps.indices.contains(source),
              library.pinnedTopApps.indices.contains(target),
              source != target else { return false }
        let appID = library.pinnedTopApps.remove(at: source)
        library.pinnedTopApps.insert(appID, at: target)
        return true
    }

    // MARK: Pin / dock reference maintenance

    /// Removes references to a folder from all dock configurations and pins.
    public static func removeFolderEverywhere(_ folderID: UUID, from config: inout ConfigDocument) {
        LibraryOps.dissolveFolder(folderID, in: &config.library)
        for key in Array(config.displays.keys) {
            guard var profile = config.displays[key] else { continue }
            for index in profile.docks.indices {
                profile.docks[index].pinned.removeAll { $0 == .folder(folderID) }
            }
            config.displays[key] = profile
        }
    }

    /// Removes a deleted app from dock pins but keeps deduplicated folder references intact.
    public static func removeAppPins(_ appID: String, from config: inout ConfigDocument) {
        for key in Array(config.displays.keys) {
            guard var profile = config.displays[key] else { continue }
            for index in profile.docks.indices {
                profile.docks[index].pinned.removeAll { $0 == .app(appID) }
            }
            config.displays[key] = profile
        }
    }
}
