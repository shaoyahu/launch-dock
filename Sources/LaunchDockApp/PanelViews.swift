import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LaunchDockCore

// MARK: - Helpers

func loadFirstString(from providers: [NSItemProvider], completion: @escaping (String) -> Void) {
    guard let provider = providers.first else { return }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
        guard let string = object as? String else { return }
        DispatchQueue.main.async { completion(string) }
    }
}

extension Edge {
    var shelfSymbol: String {
        switch self {
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .bottom: return "arrow.down"
        case .top: return "arrow.up"
        }
    }

    /// Panel silhouette: flush to the physical screen edge, generously rounded toward the desktop.
    func panelShape(radius: CGFloat = 30) -> UnevenRoundedRectangle {
        switch self {
        case .left:
            return UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: radius, topTrailingRadius: radius)
        case .right:
            return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, bottomTrailingRadius: 0, topTrailingRadius: 0)
        case .bottom:
            return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: radius)
        case .top:
            return UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: 0)
        }
    }
}

extension View {
    /// Liquid Glass on macOS 26+, with a matching regular-material fallback for older systems.
    @ViewBuilder
    func launchDockGlassSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.background(shape.fill(Color.clear).glassEffect(.regular, in: shape))
        } else {
            self.background(shape.fill(.regularMaterial))
        }
    }
}

struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

func launchpadGridColumns(_ metrics: LaunchpadGridMetrics) -> [GridItem] {
    Array(
        repeating: GridItem(.fixed(LaunchpadGridMetrics.tileWidth), spacing: LaunchpadGridMetrics.columnSpacing, alignment: .top),
        count: metrics.columns
    )
}

// MARK: - App tile

struct AppTileView: View {
    @ObservedObject var model: AppModel
    let appID: String
    let iconSize: CGFloat
    let showLabel: Bool
    let showRunningIndicator: Bool
    let showBadge: Bool
    let onTap: () -> Void

    var body: some View {
        let app = model.config.library.apps[appID]
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    if let app {
                        Image(nsImage: model.icon(for: app))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: iconSize, height: iconSize)
                            .shadow(color: Color.black.opacity(0.16), radius: 5, x: 0, y: 3)
                            .opacity(app.isMissing ? 0.45 : 1.0)
                    } else {
                        Image(systemName: "questionmark.square.dashed")
                            .font(.system(size: iconSize * 0.64, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: iconSize, height: iconSize)
                    }
                    if showRunningIndicator, let app, !app.isMissing, model.runningBundleIDs.contains(appID) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                            .offset(x: 2, y: 2)
                    }
                }
                if showBadge, let app, let badge = model.badge(for: app) {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 8, y: -8)
                }
            }
            .frame(width: iconSize, height: iconSize)

            if showLabel {
                Text(app?.name ?? L10n.t(.removedAppLabel))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(app?.isMissing == true ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: max(iconSize, 88))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(app?.name ?? L10n.t(.removedAppAccessibility))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

struct FolderIconView: View {
    @ObservedObject var model: AppModel
    let folderID: UUID
    let size: CGFloat

    var body: some View {
        let folder = model.config.library.folders[folderID]
        let previews = Array((folder?.appIDs ?? []).prefix(4))
        let radius = size * 0.225
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            if previews.isEmpty {
                Image(systemName: "folder.fill")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)], spacing: 3) {
                    ForEach(previews, id: \.self) { appID in
                        if let app = model.config.library.apps[appID] {
                            Image(nsImage: model.icon(for: app))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: size * 0.30, height: size * 0.30)
                        } else {
                            Image(systemName: "questionmark.square.dashed")
                                .font(.system(size: size * 0.22))
                                .foregroundStyle(.secondary)
                                .frame(width: size * 0.30, height: size * 0.30)
                        }
                    }
                }
                .padding(size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 2)
    }
}

/// Apple-style Launchpad glyph: a frosted white squircle holding a 3 × 3 grid of colorful tiles.
struct LaunchpadGlyph: View {
    let size: CGFloat

    private static let palette: [Color] = [
        Color(red: 0.04, green: 0.52, blue: 1.00),
        Color(red: 0.19, green: 0.82, blue: 0.35),
        Color(red: 1.00, green: 0.62, blue: 0.04),
        Color(red: 1.00, green: 0.22, blue: 0.37),
        Color(red: 0.75, green: 0.35, blue: 0.95),
        Color(red: 0.39, green: 0.82, blue: 1.00),
        Color(red: 1.00, green: 0.84, blue: 0.04),
        Color(red: 0.37, green: 0.36, blue: 0.90),
        Color(red: 0.40, green: 0.83, blue: 0.81)
    ]

    var body: some View {
        let cell = size * 0.17
        let gap = size * 0.055
        let radius = size * 0.235
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { column in
                        RoundedRectangle(cornerRadius: cell * 0.28, style: .continuous)
                            .fill(Self.palette[row * 3 + column])
                            .frame(width: cell, height: cell)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.96), Color.white.opacity(0.76)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.8), lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.20), radius: 4, x: 0, y: 2)
    }
}

// MARK: - Dock strip

struct DockStripView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let onLauncher: () -> Void
    let onAppTap: (String) -> Void
    let onFolderTap: (UUID) -> Void

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var stripShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DockStripCalculator.cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let dock {
                let items = Array(dock.pinned.enumerated())
                GeometryReader { geometry in
                    if dock.edge.isVertical {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: CGFloat(dock.appearance.spacing)) {
                                ForEach(items, id: \.offset) { item in
                                    content(item.element, dock: dock)
                                }
                            }
                            .padding(DockStripCalculator.padding)
                            .frame(
                                minWidth: geometry.size.width,
                                minHeight: geometry.size.height,
                                alignment: .center
                            )
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: CGFloat(dock.appearance.spacing)) {
                                ForEach(items, id: \.offset) { item in
                                    content(item.element, dock: dock)
                                }
                            }
                            .padding(DockStripCalculator.padding)
                            .frame(
                                minWidth: geometry.size.width,
                                minHeight: geometry.size.height,
                                alignment: .center
                            )
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .launchDockGlassSurface(in: stripShape)
        .clipShape(stripShape)
        .overlay(
            stripShape
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.text], isTargeted: nil) { providers in
            loadFirstString(from: providers) { payload in
                if let parsed = DragPayload.parseApp(payload) {
                    model.pinAppToDock(appID: parsed.appID, displayUUID: displayUUID, dockID: dockID)
                }
            }
            return true
        }
    }

    @ViewBuilder
    private func content(_ item: PinnedItem, dock: DockConfig) -> some View {
        switch item {
        case .launcher:
            Button(action: onLauncher) {
                LaunchpadGlyph(size: CGFloat(dock.appearance.iconSize))
            }
            .buttonStyle(DockPressStyle())
            .accessibilityLabel(L10n.t(.launchpad))
            .help(L10n.t(.launchpad))
        case .app(let appID):
            let isRunning = dock.behavior.showRunningIndicators
                && model.runningBundleIDs.contains(appID)
                && model.config.library.apps[appID]?.isMissing != true
            AppTileView(
                model: model,
                appID: appID,
                iconSize: CGFloat(dock.appearance.iconSize),
                showLabel: dock.appearance.showLabels,
                showRunningIndicator: false,
                showBadge: dock.behavior.showBadges,
                onTap: { onAppTap(appID) }
            )
            .overlay(alignment: dockIndicatorAlignment(dock.edge)) {
                if isRunning {
                    Circle()
                        .fill(Color.primary.opacity(0.85))
                        .frame(width: 5, height: 5)
                        .offset(x: dockIndicatorOffset(dock.edge).width, y: dockIndicatorOffset(dock.edge).height)
                        .allowsHitTesting(false)
                }
            }
        case .folder(let folderID):
            folderItem(folderID: folderID, dock: dock)
        case .separator:
            Group {
                if dock.edge.isVertical {
                    Capsule().fill(Color.primary.opacity(0.16)).frame(width: 32, height: 1)
                } else {
                    Capsule().fill(Color.primary.opacity(0.16)).frame(width: 1, height: 32)
                }
            }
            .padding(dock.edge.isVertical ? .vertical : .horizontal, 2)
        }
    }

    private func dockIndicatorAlignment(_ edge: Edge) -> Alignment {
        switch edge {
        case .left: return .trailing
        case .right: return .leading
        case .bottom: return .bottom
        case .top: return .top
        }
    }

    private func dockIndicatorOffset(_ edge: Edge) -> CGSize {
        switch edge {
        case .left: return CGSize(width: 6, height: 0)
        case .right: return CGSize(width: -6, height: 0)
        case .bottom: return CGSize(width: 0, height: 6)
        case .top: return CGSize(width: 0, height: -6)
        }
    }

    @ViewBuilder
    private func folderItem(folderID: UUID, dock: DockConfig) -> some View {
        if let folder = model.config.library.folders[folderID] {
            VStack(spacing: 4) {
                FolderIconView(model: model, folderID: folderID, size: CGFloat(dock.appearance.iconSize))
                if dock.appearance.showLabels {
                    Text(folder.name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(1)
                        .frame(width: CGFloat(dock.appearance.iconSize) + 18)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onFolderTap(folderID) }
            .onDrop(of: [.text], isTargeted: nil) { providers in
                loadFirstString(from: providers) { payload in
                    model.dropAppOnPinnedFolder(payload: payload, folderID: folderID)
                }
                return true
            }
        }
    }
}

// MARK: - Drop delegates

struct NodeDropDelegate: DropDelegate {
    let target: LibraryNode
    let tileWidth: CGFloat
    let onHover: (Bool) -> Void
    let onDropPayload: (String, LibraryNode, CGFloat, CGFloat) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        onHover(true)
    }

    func dropExited(info: DropInfo) {
        onHover(false)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        onHover(false)
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let location = info.location
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = object as? String else { return }
            DispatchQueue.main.async {
                onDropPayload(payload, target, location.x, tileWidth)
            }
        }
        return true
    }
}

// MARK: - Launchpad panel

final class LaunchpadPanelState: ObservableObject {
    @Published var query: String = ""
    @Published var pageIndex: Int = 0
    @Published var openFolderID: UUID?
    @Published var shelfDropTargeted = false
}

struct LaunchpadPanelView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let onDismiss: () -> Void

    @StateObject private var state = LaunchpadPanelState()
    @FocusState private var searchFocused: Bool

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }
    private var edge: Edge { dock?.edge ?? .left }
    private var library: AppLibrary { model.config.library }
    private var pages: [[LibraryNode]] { library.pages.isEmpty ? [[]] : library.pages }
    private var trimmedQuery: String { state.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchResults: [LibrarySearchResult] {
        trimmedQuery.isEmpty ? [] : LibrarySearch.search(library: library, query: trimmedQuery)
    }

    var body: some View {
        GeometryReader { geometry in
            let metrics = LaunchpadGridMetrics.metrics(for: geometry.size)
            VStack(spacing: LaunchpadGridMetrics.sectionSpacing) {
                header
                    .frame(height: LaunchpadGridMetrics.headerHeight)
                Group {
                    if !trimmedQuery.isEmpty {
                        searchContent(metrics: metrics)
                    } else if let folderID = state.openFolderID, library.folders[folderID] != nil {
                        FolderOverlayView(
                            model: model,
                            folderID: folderID,
                            showBadges: dock?.behavior.showBadges ?? false,
                            metrics: metrics,
                            onClose: { withAnimation(.easeOut(duration: 0.18)) { state.openFolderID = nil } },
                            onDismiss: onDismiss
                        )
                    } else {
                        libraryContent(metrics: metrics)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
                    .frame(height: LaunchpadGridMetrics.footerHeight)
            }
            .padding(.horizontal, LaunchpadGridMetrics.horizontalPadding)
            .padding(.vertical, LaunchpadGridMetrics.verticalPadding)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .launchDockGlassSurface(in: edge.panelShape())
            .overlay(
                edge.panelShape()
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .onAppear {
                searchFocused = true
                applyPendingFolderIfNeeded()
                scheduleReflow(capacity: metrics.capacity)
            }
            .onChange(of: metrics.capacity) { _, newCapacity in
                scheduleReflow(capacity: newCapacity)
            }
        }
        .onChange(of: model.searchFocusToken) { _, _ in
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: model.openFolderToken) { _, _ in
            applyPendingFolderIfNeeded()
        }
        .onChange(of: state.query) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let count = trimmed.isEmpty ? 0 : LibrarySearch.search(library: library, query: trimmed).count
            model.logSearchQueryChanged(query: newValue, resultCount: count)
        }
        .onChange(of: pages.count) { _, newCount in
            if state.pageIndex >= newCount { state.pageIndex = max(0, newCount - 1) }
        }
        .onExitCommand { onDismiss() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Text(L10n.t(.launchpad))
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            searchField
            openSettingsButton
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(L10n.t(.searchPlaceholder), text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .focused($searchFocused)
                .onSubmit {
                    if let first = searchResults.first {
                        model.launchApp(first.appID)
                        onDismiss()
                    }
                }
            if !state.query.isEmpty {
                Button(action: { state.query = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t(.clearSearch))
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 228, height: 36)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var openSettingsButton: some View {
        Button {
            onDismiss()
            DispatchQueue.main.async { model.onOpenSettings?() }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(DockPressStyle())
        .keyboardShortcut(",", modifiers: .command)
        .help(L10n.t(.settings))
        .accessibilityLabel(L10n.t(.settings))
    }

    // MARK: Search

    private func searchContent(metrics: LaunchpadGridMetrics) -> some View {
        Group {
            if searchResults.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32, weight: .light))
                    Text(L10n.t(.noMatchingApps))
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: LaunchpadGridMetrics.rowSpacing) {
                        ForEach(searchResults, id: \.appID) { result in
                            VStack(spacing: 2) {
                                AppTileView(
                                    model: model,
                                    appID: result.appID,
                                    iconSize: LaunchpadGridMetrics.iconSize,
                                    showLabel: true,
                                    showRunningIndicator: true,
                                    showBadge: dock?.behavior.showBadges ?? false,
                                    onTap: {
                                        model.launchApp(result.appID)
                                        onDismiss()
                                    }
                                )
                                if let folderName = result.folderName {
                                    Text(folderName)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(width: LaunchpadGridMetrics.tileWidth - 8)
                                }
                            }
                            .frame(width: LaunchpadGridMetrics.tileWidth, alignment: .top)
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: Library pages

    private func libraryContent(metrics: LaunchpadGridMetrics) -> some View {
        let nodes = pages.indices.contains(state.pageIndex) ? pages[state.pageIndex] : []
        return Group {
            if nodes.isEmpty {
                emptyLibraryView
            } else {
                LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: LaunchpadGridMetrics.rowSpacing) {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                        LibraryNodeTile(
                            model: model,
                            node: node,
                            pageIndex: state.pageIndex,
                            showBadges: dock?.behavior.showBadges ?? false,
                            onOpenFolder: { folderID in
                                withAnimation(.easeOut(duration: 0.18)) { state.openFolderID = folderID }
                            },
                            onLaunch: { appID in
                                model.launchApp(appID)
                                onDismiss()
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .onDrop(of: [.text], isTargeted: nil) { providers in
                    loadFirstString(from: providers) { payload in
                        model.handleLibraryDropToEnd(payload: payload, page: state.pageIndex)
                    }
                    return true
                }
            }
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text(L10n.t(.noAppsYet))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            Button {
                onDismiss()
                DispatchQueue.main.async { model.onOpenSettings?() }
            } label: {
                Label(L10n.t(.openSettings), systemImage: "gearshape")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(DockPressStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: LaunchpadGridMetrics.footerSpacing) {
            HStack(spacing: 7) {
                if pages.count > 1 && trimmedQuery.isEmpty {
                    ForEach(Array(pages.indices), id: \.self) { index in
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                state.pageIndex = index
                            }
                        } label: {
                            Capsule()
                                .fill(index == state.pageIndex ? Color.primary.opacity(0.85) : Color.primary.opacity(0.22))
                                .frame(width: index == state.pageIndex ? 20 : 7, height: 7)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.t(.pageAccessibility, "\(index + 1)"))
                    }
                }
            }
            .frame(height: LaunchpadGridMetrics.dotsHeight)

            dockShelf
                .frame(height: LaunchpadGridMetrics.shelfHeight)
        }
        .frame(maxWidth: .infinity)
    }

    private var displayName: String {
        model.displays.first(where: { $0.uuid == displayUUID })?.name ?? L10n.t(.displayFallback)
    }

    private var dockShelf: some View {
        let edge = dock?.edge ?? .left
        let pinned = dock?.pinned ?? []
        let label = "\(displayName) · \(edge.displayName)"
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: edge.shelfSymbol)
                    .font(.system(size: 10, weight: .bold))
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(state.shelfDropTargeted ? Color.accentColor : Color.secondary)
            .frame(maxWidth: 140, alignment: .leading)
            .layoutPriority(1)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 20)

            shelfPinnedPreview(pinned)

            Button {
                model.addSeparator(displayUUID: displayUUID, dockID: dockID)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .heavy))
                    Text(L10n.t(.spacer))
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(DockPressStyle())
            .help(L10n.t(.addSpacer))
            .accessibilityLabel(L10n.t(.addSpacer))
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: LaunchpadGridMetrics.shelfHeight)
        .background(
            Capsule().fill(state.shelfDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
        )
        .overlay(
            Capsule().strokeBorder(
                state.shelfDropTargeted ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.16),
                style: StrokeStyle(lineWidth: 1, dash: state.shelfDropTargeted ? [] : [4, 3])
            )
        )
        .onDrop(of: [.text], isTargeted: $state.shelfDropTargeted) { providers in
            loadFirstString(from: providers) { payload in
                if let parsed = DragPayload.parseApp(payload) {
                    model.pinAppToDock(appID: parsed.appID, displayUUID: displayUUID, dockID: dockID)
                } else if let folderID = DragPayload.parseFolder(payload) {
                    model.pinFolderToDock(folderID: folderID, displayUUID: displayUUID, dockID: dockID)
                }
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t(.pinToShelf, label))
    }

    @ViewBuilder
    private func shelfPinnedPreview(_ pinned: [PinnedItem]) -> some View {
        if pinned.isEmpty {
            Text(L10n.t(.empty))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(pinned.enumerated()), id: \.offset) { _, item in
                        shelfItem(item)
                    }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 28)
        }
    }

    @ViewBuilder
    private func shelfItem(_ item: PinnedItem) -> some View {
        switch item {
        case .launcher:
            LaunchpadGlyph(size: 22)
        case .app(let bundleID):
            if let app = library.apps[bundleID] {
                Image(nsImage: model.icon(for: app))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .opacity(app.isMissing ? 0.45 : 1)
                    .help(app.name)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
        case .folder(let folderID):
            Image(systemName: "folder.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, height: 22)
                .help(library.folders[folderID]?.name ?? L10n.t(.folder))
        case .separator:
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.primary.opacity(0.30))
                .frame(width: 1.5, height: 18)
                .padding(.horizontal, 3)
        }
    }

    // MARK: Helpers

    private func scheduleReflow(capacity: Int) {
        DispatchQueue.main.async {
            model.reflowPagesIfNeeded(capacity: capacity)
        }
    }

    private func applyPendingFolderIfNeeded() {
        if let folderID = model.takePendingOpenFolder(), model.config.library.folders[folderID] != nil {
            state.query = ""
            state.openFolderID = folderID
        }
    }
}

// MARK: - Library node tile (merge / folder drop target)

final class LibraryNodeTileState: ObservableObject {
    @Published var dropHovered = false
}

struct LibraryNodeTile: View {
    @ObservedObject var model: AppModel
    let node: LibraryNode
    let pageIndex: Int
    let showBadges: Bool
    let onOpenFolder: (UUID) -> Void
    let onLaunch: (String) -> Void
    @StateObject private var state = LibraryNodeTileState()

    private var hoverSymbol: String {
        if case .folder = node { return "arrow.down.circle.fill" }
        return "plus.circle.fill"
    }

    var body: some View {
        Group {
            switch node {
            case .app(let appID):
                AppTileView(
                    model: model,
                    appID: appID,
                    iconSize: LaunchpadGridMetrics.iconSize,
                    showLabel: true,
                    showRunningIndicator: true,
                    showBadge: showBadges,
                    onTap: { onLaunch(appID) }
                )
                .onDrag { NSItemProvider(object: DragPayload.app(appID) as NSString) }
            case .folder(let folderID):
                if let folder = model.config.library.folders[folderID] {
                    VStack(spacing: 6) {
                        FolderIconView(model: model, folderID: folderID, size: LaunchpadGridMetrics.iconSize)
                        Text(folder.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: LaunchpadGridMetrics.tileWidth - 4)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { onOpenFolder(folderID) }
                    .onDrag { NSItemProvider(object: DragPayload.folder(folderID) as NSString) }
                }
            }
        }
        .frame(width: LaunchpadGridMetrics.tileWidth, height: LaunchpadGridMetrics.tileHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(state.dropHovered ? Color.accentColor.opacity(0.10) : Color.clear)
        )
        .overlay(alignment: .topTrailing) {
            if state.dropHovered {
                Image(systemName: hoverSymbol)
                    .font(.system(size: 19, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .offset(x: -2, y: -2)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .scaleEffect(state.dropHovered ? 1.06 : 1)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: state.dropHovered)
        .onDrop(
            of: [.text],
            delegate: NodeDropDelegate(
                target: node,
                tileWidth: LaunchpadGridMetrics.tileWidth,
                onHover: { state.dropHovered = $0 },
                onDropPayload: { payload, target, locationX, tileWidth in
                    model.handleLibraryDrop(payload: payload, target: target, locationX: locationX, tileWidth: tileWidth, page: pageIndex)
                }
            )
        )
    }
}

// MARK: - Folder overlay

final class FolderOverlayState: ObservableObject {
    @Published var dropTargeted = false
}

struct FolderOverlayView: View {
    @ObservedObject var model: AppModel
    let folderID: UUID
    let showBadges: Bool
    let metrics: LaunchpadGridMetrics
    let onClose: () -> Void
    let onDismiss: () -> Void
    @StateObject private var state = FolderOverlayState()

    var body: some View {
        let folder = model.config.library.folders[folderID]
        let appIDs = folder?.appIDs ?? []
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L10n.t(.back))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                }
                .buttonStyle(DockPressStyle())
                .accessibilityLabel(L10n.t(.back))

                Text(folder?.name ?? L10n.t(.folder))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Button(L10n.t(.dissolveFolder)) {
                    model.dissolveFolder(folderID)
                    onClose()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.red.opacity(0.08)))
            }

            ScrollView {
                LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: LaunchpadGridMetrics.rowSpacing) {
                    ForEach(appIDs, id: \.self) { appID in
                        AppTileView(
                            model: model,
                            appID: appID,
                            iconSize: LaunchpadGridMetrics.iconSize,
                            showLabel: true,
                            showRunningIndicator: true,
                            showBadge: showBadges,
                            onTap: {
                                model.launchApp(appID)
                                onDismiss()
                            }
                        )
                        .frame(width: LaunchpadGridMetrics.tileWidth, height: LaunchpadGridMetrics.tileHeight, alignment: .top)
                        .onDrag { NSItemProvider(object: DragPayload.app(appID, sourceFolder: folderID) as NSString) }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 11, weight: .semibold))
                Text(L10n.t(.dragOutOfFolderHint))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(state.dropTargeted ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Capsule().fill(state.dropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(
                Capsule().strokeBorder(
                    state.dropTargeted ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.18),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            )
            .onDrop(of: [.text], isTargeted: $state.dropTargeted) { providers in
                loadFirstString(from: providers) { payload in
                    if let parsed = DragPayload.parseApp(payload) {
                        model.moveAppOutOfFolder(appID: parsed.appID, folderID: folderID)
                    }
                }
                return true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
