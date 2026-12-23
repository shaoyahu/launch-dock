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

/// Shared press feedback for ordinary buttons: a clear press-down scale and dim, followed by a
/// slightly bouncy spring release so a click is visibly acknowledged.
struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

final class TapFeedbackState: ObservableObject {
    @Published var pulsing = false
    private var resetWork: DispatchWorkItem?

    /// Quick shrink followed by a bouncy restore: visible click acknowledgement for every tile
    /// without attaching a competing drag gesture (SwiftUI Buttons swallow `.onDrag` on modern
    /// macOS, and a simultaneous DragGesture(minimumDistance: 0) swallows taps).
    func trigger() {
        resetWork?.cancel()
        withAnimation(.easeOut(duration: 0.06)) {
            pulsing = true
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.52)) {
                self?.pulsing = false
            }
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }
}

/// Tap feedback for draggable tiles: fires the action on click and plays a bounce pulse that
/// stays compatible with `.onDrag` and `.contextMenu`.
extension View {
    func dockTileTapFeedback(_ action: @escaping () -> Void) -> some View {
        modifier(DockTileTapFeedbackModifier(action: action))
    }
}

struct DockTileTapFeedbackModifier: ViewModifier {
    let action: () -> Void
    @StateObject private var state = TapFeedbackState()

    func body(content: Content) -> some View {
        content
            .scaleEffect(state.pulsing ? 0.84 : 1)
            .opacity(state.pulsing ? 0.68 : 1)
            .onTapGesture {
                state.trigger()
                action()
            }
    }
}

func launchpadGridColumns(_ metrics: LaunchpadGridMetrics) -> [GridItem] {
    Array(
        repeating: GridItem(.fixed(LaunchpadGridMetrics.tileWidth), spacing: LaunchpadGridMetrics.columnSpacing, alignment: .top),
        count: metrics.columns
    )
}

// MARK: - App tile

/// Leaf tile: reads the model through a plain reference so only its observing parent re-renders
/// the grid/strip once per real model change, instead of every tile subscribing independently.
struct AppTileView: View {
    let model: AppModel
    let appID: String
    let iconSize: CGFloat
    let showLabel: Bool
    let showRunningIndicator: Bool
    let showBadge: Bool
    let onTap: () -> Void

    var body: some View {
        let app = model.config.library.apps[appID]
        let isRunning = showRunningIndicator
            && app.map { !$0.isMissing && model.runningBundleIDs.contains(appID) } == true
        let badge = showBadge ? app.flatMap { model.badge(for: $0) } : nil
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
                    if isRunning {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                            .offset(x: 2, y: 2)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .animation(PanelMotion.indicator, value: isRunning)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 8, y: -8)
                        .transition(.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity))
                }
            }
            .animation(PanelMotion.indicator, value: badge)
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
        .dockTileTapFeedback(onTap)
        .help(app?.name ?? L10n.t(.removedAppAccessibility))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(app?.name ?? L10n.t(.removedAppAccessibility))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

struct FolderIconView: View {
    let model: AppModel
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

// MARK: - Pinned strip drag & drop

enum PinnedDragType {
    static let marker = "launchdock-pin-item"

    static func makeProvider() -> NSItemProvider {
        NSItemProvider(object: marker as NSString)
    }
}

/// Shared state for dragging a pinned item within one strip.
final class PinDragState: ObservableObject {
    /// Index currently highlighted as the drop destination.
    @Published var hoverIndex: Int?
    var sourceIndex: Int?
    var onActiveChange: ((Bool) -> Void)?
    private var active = false
    private var releaseTimer: Timer?
    private var releasedAt: Date?

    func begin(at index: Int) {
        sourceIndex = index
        releasedAt = nil
        if hoverIndex != nil { hoverIndex = nil }
        if !active {
            active = true
            onActiveChange?(true)
        }
        startReleaseWatch()
    }

    func hover(_ index: Int?) {
        if hoverIndex != index { hoverIndex = index }
    }

    func end() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        releasedAt = nil
        sourceIndex = nil
        if hoverIndex != nil { hoverIndex = nil }
        if active {
            active = false
            onActiveChange?(false)
        }
    }

    /// `.onDrag` has no end callback when dropped outside a target; poll the mouse button to
    /// reset stale drag state. A short grace period after mouse-up lets an in-bounds `performDrop`
    /// run first (the timer can tick between the mouse-up event and the drop callback).
    private func startReleaseWatch() {
        releaseTimer?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self else { return }
            if NSEvent.pressedMouseButtons & 1 == 0 {
                if let releasedAt = self.releasedAt {
                    if Date().timeIntervalSince(releasedAt) >= 0.3 {
                        self.end()
                    }
                } else {
                    self.releasedAt = Date()
                }
            } else {
                self.releasedAt = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }

    deinit {
        releaseTimer?.invalidate()
    }
}

struct PinItemDropDelegate: DropDelegate {
    let targetIndex: Int
    let dragState: PinDragState
    let onReorder: (Int, Int) -> Void
    let onExternalPayload: (String, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        guard let source = dragState.sourceIndex else { return }
        if source == targetIndex { return }
        dragState.hover(targetIndex)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: dragState.sourceIndex != nil ? .move : .copy)
    }

    func dropExited(info: DropInfo) {
        if dragState.hoverIndex == targetIndex {
            dragState.hover(nil)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = dragState.sourceIndex {
            dragState.end()
            onReorder(source, targetIndex)
            return true
        }
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = object as? String else { return }
            DispatchQueue.main.async {
                onExternalPayload(payload, targetIndex)
            }
        }
        return true
    }
}

struct StripDropDelegate: DropDelegate {
    let dragState: PinDragState
    let onPinDrop: (Int?) -> Void
    let onExternalPayload: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: dragState.sourceIndex != nil ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = dragState.sourceIndex {
            dragState.end()
            onPinDrop(source)
            return true
        }
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = object as? String else { return }
            DispatchQueue.main.async {
                onExternalPayload(payload)
            }
        }
        return true
    }
}

struct DockStripView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let presentation: PanelPresentation
    let onLauncher: () -> Void
    let onAppTap: (String) -> Void
    let onFolderTap: (UUID) -> Void
    let onStripInteraction: (Bool) -> Void
    @StateObject private var dragState = PinDragState()

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var edge: Edge { dock?.edge ?? .left }

    private var stripShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DockStripCalculator.cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let dock {
                GeometryReader { geometry in
                    if dock.edge.isVertical {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: CGFloat(dock.appearance.spacing)) {
                                ForEach(Array(dock.pinned.enumerated()), id: \.offset) { item in
                                    pinnedCell(item.element, index: item.offset, dock: dock)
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
                                ForEach(Array(dock.pinned.enumerated()), id: \.offset) { item in
                                    pinnedCell(item.element, index: item.offset, dock: dock)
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
        .onDrop(
            of: [.text],
            delegate: StripDropDelegate(
                dragState: dragState,
                onPinDrop: { source in handlePinDropAtEnd(source) },
                onExternalPayload: { payload in handleStripExternalDrop(payload) }
            )
        )
        .onAppear {
            dragState.onActiveChange = onStripInteraction
        }
        .onDisappear {
            dragState.end()
        }
        .panelPresence(
            presentation,
            edge: edge,
            slideDistance: 28,
            hiddenScale: 0.96,
            show: PanelMotion.stripShow,
            hide: PanelMotion.stripHide
        )
    }

    // MARK: Pinned cells

    @ViewBuilder
    private func pinnedCell(_ item: PinnedItem, index: Int, dock: DockConfig) -> some View {
        let cell = content(item, dock: dock)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 2)
                    )
                    .opacity(dragState.hoverIndex == index ? 1 : 0)
                    .animation(PanelMotion.dropHighlight, value: dragState.hoverIndex)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
        Group {
            if item == .separator {
                cell
                    .onDrag({
                        dragState.begin(at: index)
                        return PinnedDragType.makeProvider()
                    }, preview: {
                        separatorDragPreview(dock)
                    })
            } else {
                cell.onDrag {
                    dragState.begin(at: index)
                    return PinnedDragType.makeProvider()
                }
            }
        }
        .contextMenu {
            contextMenu(for: item, at: index, dock: dock)
        }
        .onDrop(
            of: [.text],
            delegate: PinItemDropDelegate(
                targetIndex: index,
                dragState: dragState,
                onReorder: { source, target in
                    model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: target)
                },
                onExternalPayload: { payload, target in
                    handleExternalDrop(payload, at: target, targetItem: item)
                }
            )
        )
    }

    private func separatorDragPreview(_ dock: DockConfig) -> some View {
        Group {
            if dock.edge.isVertical {
                Capsule().fill(Color.primary.opacity(0.55)).frame(width: 32, height: 3)
            } else {
                Capsule().fill(Color.primary.opacity(0.55)).frame(width: 3, height: 32)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.96).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func contextMenu(for item: PinnedItem, at index: Int, dock: DockConfig) -> some View {
        switch item {
        case .launcher:
            Button(L10n.t(.contextOpenLaunchpad)) { onLauncher() }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .separator:
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .folder(let folderID):
            Button(L10n.t(.contextOpenFolder)) { onFolderTap(folderID) }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .app(let appID):
            let running = model.isRunning(appID)
            Button(L10n.t(.contextOpen)) { model.launchApp(appID) }
            Divider()
            Button(L10n.t(.contextHide)) { model.hideApp(appID) }
                .disabled(!running)
            Button(L10n.t(.contextQuit)) { model.quitApp(appID) }
                .disabled(!running)
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        }
    }

    private func unpin(at index: Int) {
        model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
    }

    private func handlePinDropAtEnd(_ source: Int?) {
        guard let source, let dock else { return }
        let last = dock.pinned.count - 1
        guard last >= 0, source != last else { return }
        model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: last)
    }

    private func handleExternalDrop(_ payload: String, at index: Int, targetItem: PinnedItem) {
        if let parsed = DragPayload.parseApp(payload) {
            if case .folder(let folderID) = targetItem {
                // Preserve the existing behavior: dropping an app onto a pinned folder adds it
                // to that folder's contents rather than pinning a duplicate.
                model.dropAppOnPinnedFolder(payload: payload, folderID: folderID)
            } else {
                model.insertPin(item: .app(parsed.appID), at: index, displayUUID: displayUUID, dockID: dockID)
            }
        } else if let folderID = DragPayload.parseFolder(payload) {
            model.insertPin(item: .folder(folderID), at: index, displayUUID: displayUUID, dockID: dockID)
        }
    }

    private func handleStripExternalDrop(_ payload: String) {
        if let parsed = DragPayload.parseApp(payload) {
            model.pinAppToDock(appID: parsed.appID, displayUUID: displayUUID, dockID: dockID)
        } else if let folderID = DragPayload.parseFolder(payload) {
            model.pinFolderToDock(folderID: folderID, displayUUID: displayUUID, dockID: dockID)
        }
    }

    @ViewBuilder
    private func content(_ item: PinnedItem, dock: DockConfig) -> some View {
        switch item {
        case .launcher:
            LaunchpadGlyph(size: CGFloat(dock.appearance.iconSize))
                .contentShape(Rectangle())
                .dockTileTapFeedback(onLauncher)
                .accessibilityLabel(L10n.t(.launchpad))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onLauncher() }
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
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(PanelMotion.indicator, value: isRunning)
        case .folder(let folderID):
            folderItem(folderID: folderID, dock: dock)
        case .separator:
            Group {
                if dock.edge.isVertical {
                    Capsule()
                        .fill(Color.primary.opacity(0.20))
                        .frame(width: DockStripCalculator.separatorCrossLength, height: DockStripCalculator.separatorLine)
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.20))
                        .frame(width: DockStripCalculator.separatorLine, height: DockStripCalculator.separatorCrossLength)
                }
            }
            .frame(
                width: dock.edge.isVertical ? DockStripCalculator.separatorCrossLength : DockStripCalculator.separatorGrabLength,
                height: dock.edge.isVertical ? DockStripCalculator.separatorGrabLength : DockStripCalculator.separatorCrossLength
            )
            .contentShape(Rectangle())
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
            .dockTileTapFeedback { onFolderTap(folderID) }
            .accessibilityLabel(folder.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onFolderTap(folderID) }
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
    @Published var openFolderID: UUID?
    @Published var shelfDropTargeted = false
}

struct LaunchpadPanelView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let presentation: PanelPresentation
    let onDismiss: () -> Void

    @StateObject private var state = LaunchpadPanelState()
    @FocusState private var searchFocused: Bool

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }
    private var edge: Edge { dock?.edge ?? .left }
    private var library: AppLibrary { model.config.library }
    /// All apps/folders in reading order across the stored pages; the panel scrolls vertically.
    private var flatNodes: [FlatLibraryNode] { LibraryOps.flattenedNodes(in: library) }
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
                            .transition(.opacity.combined(with: .offset(y: 6)))
                    } else if let folderID = state.openFolderID, library.folders[folderID] != nil {
                        FolderOverlayView(
                            model: model,
                            folderID: folderID,
                            showBadges: dock?.behavior.showBadges ?? false,
                            metrics: metrics,
                            onClose: { withAnimation(PanelMotion.contentSwap) { state.openFolderID = nil } },
                            onDismiss: onDismiss
                        )
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.92)).combined(with: .offset(y: 8)),
                            removal: .opacity.combined(with: .scale(scale: 0.96))
                        ))
                    } else {
                        libraryContent(metrics: metrics)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(PanelMotion.contentSwap, value: state.openFolderID)
                .animation(PanelMotion.quickSwap, value: trimmedQuery.isEmpty)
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
            .panelPresence(
                presentation,
                edge: edge,
                slideDistance: 34,
                hiddenScale: 0.965,
                show: PanelMotion.panelShow,
                hide: PanelMotion.panelHide
            )
            .onAppear {
                searchFocused = true
                applyPendingFolderIfNeeded()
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
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 228, height: 36)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .animation(PanelMotion.quickSwap, value: state.query.isEmpty)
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
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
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
                .transition(.opacity)
            }
        }
        .animation(PanelMotion.quickSwap, value: searchResults.isEmpty)
    }

    // MARK: Library grid (continuous vertical scroll)

    private func libraryContent(metrics: LaunchpadGridMetrics) -> some View {
        let nodes = flatNodes
        return Group {
            if nodes.isEmpty {
                emptyLibraryView
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: LaunchpadGridMetrics.rowSpacing) {
                        ForEach(Array(nodes.enumerated()), id: \.offset) { _, entry in
                            LibraryNodeTile(
                                model: model,
                                node: entry.node,
                                pageIndex: entry.pageIndex,
                                showBadges: dock?.behavior.showBadges ?? false,
                                onOpenFolder: { folderID in
                                    withAnimation(PanelMotion.contentSwap) { state.openFolderID = folderID }
                                },
                                onLaunch: { appID in
                                    model.launchApp(appID)
                                    onDismiss()
                                }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onDrop(of: [.text], isTargeted: nil) { providers in
                    loadFirstString(from: providers) { payload in
                        // Append to the end of the flattened library (last stored page).
                        model.handleLibraryDropToEnd(payload: payload, page: max(0, library.pages.count - 1))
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
        dockShelf
            .frame(height: LaunchpadGridMetrics.shelfHeight)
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
        .animation(PanelMotion.dropHighlight, value: state.shelfDropTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t(.pinToShelf, label))
    }

    @ViewBuilder
    private func shelfPinnedPreview(_ pinned: [PinnedItem]) -> some View {
        Group {
            if pinned.isEmpty {
                Text(L10n.t(.empty))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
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
                .transition(.opacity)
            }
        }
        .animation(PanelMotion.quickSwap, value: pinned.isEmpty)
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
    let model: AppModel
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
                    .dockTileTapFeedback { onOpenFolder(folderID) }
                    .accessibilityLabel(folder.name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onOpenFolder(folderID) }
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
            .animation(PanelMotion.dropHighlight, value: state.dropTargeted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
