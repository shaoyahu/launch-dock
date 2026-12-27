import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LaunchDockCore

// MARK: - Helpers

/// Context menu shared by Launchpad app tiles (grid, search results, folder overlay, shelf).
/// Hiding/Quitting are only offered for apps that are currently running.
@ViewBuilder
func launchpadAppContextMenu(model: AppModel, appID: String, onOpen: @escaping () -> Void) -> some View {
    let running = model.isRunning(appID)
    let manageable = running && SystemApps.supportsHideQuit(appID)
    let pinnedTop = model.config.library.pinnedTopApps.contains(appID)
    Button(L10n.t(.contextOpen)) { onOpen() }
    if model.canShowAppMenu(for: appID) {
        RunningAppMenuSubmenu(model: model, appID: appID)
    }
    Divider()
    Button(L10n.t(.contextHide)) { _ = model.hideApp(appID) }
        .disabled(!manageable)
    Button(L10n.t(.contextQuit)) { _ = model.quitApp(appID) }
        .disabled(!manageable)
    Divider()
    if pinnedTop {
        Button(L10n.t(.contextUnpinTop)) {
            withAnimation(PanelMotion.libraryLayout) { model.unpinTopApp(appID) }
        }
    } else {
        Button(L10n.t(.contextPinToTop)) {
            withAnimation(PanelMotion.libraryLayout) { model.pinTopApp(appID) }
        }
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
        withAnimation(.easeOut(duration: 0.05)) {
            pulsing = true
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.30, dampingFraction: 0.50)) {
                self?.pulsing = false
            }
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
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
            .scaleEffect(state.pulsing ? 0.80 : 1)
            .opacity(state.pulsing ? 0.58 : 1)
            .onTapGesture {
                state.trigger()
                action()
            }
    }
}

func launchpadGridColumns(_ metrics: LaunchpadGridMetrics) -> [GridItem] {
    Array(
        repeating: GridItem(.fixed(metrics.tileWidth), spacing: metrics.columnSpacing, alignment: .top),
        count: metrics.columns
    )
}

/// Footprints used by the interactive strip while magnification hides its artwork (the AppKit
/// overlay draws the visible tiles). Keeping the exact segment sizes preserves hit targets and
/// strip layout while avoiding icon/text rendering on the hidden base layer.
private func appTilePlaceholderSize(iconSize: CGFloat, showLabel: Bool) -> CGSize {
    CGSize(
        width: showLabel ? max(iconSize, DockStripCalculator.appLabelMinWidth) : iconSize,
        height: iconSize + (showLabel ? DockStripCalculator.appLabelGap + DockStripCalculator.appLabelHeight : 0)
    )
}

private func folderTilePlaceholderSize(iconSize: CGFloat, showLabel: Bool) -> CGSize {
    CGSize(
        width: iconSize + (showLabel ? DockStripCalculator.folderLabelExtraWidth : 0),
        height: iconSize + (showLabel ? DockStripCalculator.folderLabelGap + DockStripCalculator.folderLabelHeight : 0)
    )
}

private func separatorTilePlaceholderSize(vertical: Bool) -> CGSize {
    vertical
        ? CGSize(width: DockStripCalculator.separatorCrossLength, height: DockStripCalculator.separatorGrabLength)
        : CGSize(width: DockStripCalculator.separatorGrabLength, height: DockStripCalculator.separatorCrossLength)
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
    /// Hides only the artwork while leaving the tile's hit-testing and tap gesture intact
    /// (used while the magnification overlay draws this tile's magnified copy).
    var visualHidden: Bool = false
    /// Shared strip press feedback; nil uses the self-contained Launchpad tile pulse.
    var tapFeedback: StripTapFeedbackModel? = nil
    var feedbackKey: String? = nil
    /// Runtime metadata for a transient running app that is not in the library.
    var runningApp: RunningAppSnapshot? = nil
    /// Screen edge this tile sits against; the launch bounce hops away from it (into the
    /// screen). `nil` disables the bounce (e.g. surfaces with no dock edge).
    var bounceEdge: Edge? = nil
    /// Model-derived revision passed by the AppKit magnification overlay's hosted cells. Its
    /// value is not read directly; changing it makes SwiftUI re-evaluate this view's body when
    /// badge/running/name values change, while keeping the tile's identity (and therefore its
    /// launch-bounce and tap-feedback state) stable.
    var stateKey: String = ""

    var body: some View {
        let app = model.config.library.apps[appID]
        let runtimeApp = app == nil ? runningApp : nil
        let resolvedName = app?.name ?? runtimeApp.map { model.displayName(forRunning: $0) }
        let isRunning = showRunningIndicator && (
            app.map { !$0.isMissing && model.runningBundleIDs.contains(appID) } == true
                || (runtimeApp != nil && model.runningBundleIDs.contains(appID))
        )
        let badge = showBadge ? app.flatMap { model.badge(for: $0) } : nil
        // Matches the system Dock's proportion: the badge circle overlaps the icon's top-right
        // corner. The icon artwork already has a transparent margin inside its frame, so the
        // badge stays aligned to the frame's trailing/top edges instead of being pushed outward.
        let badgeDiameter = iconSize * 0.375
        let placeholder = appTilePlaceholderSize(iconSize: iconSize, showLabel: showLabel)
        Group {
            if visualHidden {
                Color.clear.frame(width: placeholder.width, height: placeholder.height)
            } else {
                VStack(spacing: 6) {
                    ZStack(alignment: .topTrailing) {
                        ZStack(alignment: .bottomTrailing) {
                            if let app {
                                Image(nsImage: model.icon(for: app))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: iconSize, height: iconSize)
                                    .opacity(app.isMissing ? 0.45 : 1.0)
                            } else if runtimeApp != nil {
                                Image(nsImage: model.icon(forBundleID: appID))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: iconSize, height: iconSize)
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
                                .font(.system(size: iconSize * 0.208, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, iconSize * 0.104)
                                .frame(minWidth: badgeDiameter, minHeight: badgeDiameter)
                                .background(Capsule().fill(Color.red))
                                .transition(.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity))
                        }
                    }
                    .animation(PanelMotion.indicator, value: badge)
                    .frame(width: iconSize, height: iconSize)

                    if showLabel {
                        Text(resolvedName ?? L10n.t(.removedAppLabel))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(app?.isMissing == true ? Color.secondary : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: max(iconSize, 88))
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .dockTileTapFeedback(feedback: tapFeedback, key: feedbackKey, action: onTap)
        .launchBounce(
            center: model.launchBounce,
            bundleID: appID,
            edge: bounceEdge,
            iconSize: iconSize
        )
        .help(resolvedName ?? L10n.t(.removedAppAccessibility))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(resolvedName ?? L10n.t(.removedAppAccessibility))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// The optional Trash tile used in the Launchpad search results and in a dock's pinned strip.
/// Its footprint matches an app tile (icon + optional name label) so dock metrics stay in sync.
struct TrashTileView: View {
    let model: AppModel
    let iconSize: CGFloat
    let showLabel: Bool
    let onTap: () -> Void
    var visualHidden: Bool = false
    var tapFeedback: StripTapFeedbackModel? = nil
    var feedbackKey: String? = nil
    var stateKey: String = ""

    var body: some View {
        let placeholder = appTilePlaceholderSize(iconSize: iconSize, showLabel: showLabel)
        Group {
            if visualHidden {
                Color.clear.frame(width: placeholder.width, height: placeholder.height)
            } else {
                VStack(spacing: 6) {
                    Image(nsImage: model.trashIcon())
                        .resizable()
                        .interpolation(.high)
                        .frame(width: iconSize, height: iconSize)

                    if showLabel {
                        Text(L10n.t(.trash))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: max(iconSize, 88))
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .dockTileTapFeedback(feedback: tapFeedback, key: feedbackKey, action: onTap)
        .help(L10n.t(.trash))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.t(.trash))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// One mirrored native-minimized window in a dock strip: the app icon with a small window
/// glyph badge. No live thumbnail is shown (LaunchDock never requests Screen Recording).
/// The window title follows the dock's `showLabels` setting exactly like pinned app/folder
/// tiles, so mirroring a minimized window never changes the strip's thickness when labels
/// are off (and therefore never grows the reserved window-avoidance band).
struct MinimizedWindowTileView: View {
    let model: AppModel
    let entry: MinimizedWindowEntry
    let iconSize: CGFloat
    let showLabel: Bool
    let onTap: () -> Void
    var visualHidden: Bool = false
    var tapFeedback: StripTapFeedbackModel? = nil
    var feedbackKey: String? = nil
    var stateKey: String = ""

    var body: some View {
        let placeholder = folderTilePlaceholderSize(iconSize: iconSize, showLabel: showLabel)
        Group {
            if visualHidden {
                Color.clear.frame(width: placeholder.width, height: placeholder.height)
            } else {
                VStack(spacing: DockStripCalculator.folderLabelGap) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(nsImage: model.icon(forBundleID: entry.bundleID))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: iconSize, height: iconSize)
                        Image(systemName: "macwindow")
                            .font(.system(size: max(8, iconSize * 0.18), weight: .bold))
                            .foregroundStyle(.white)
                            .padding(max(3, iconSize * 0.07))
                            .background(Circle().fill(Color.black.opacity(0.62)))
                            .offset(x: 4, y: 4)
                            .allowsHitTesting(false)
                    }
                    .frame(width: iconSize, height: iconSize)

                    if showLabel {
                        Text(entry.displayTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.82))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: iconSize + DockStripCalculator.folderLabelExtraWidth)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .dockTileTapFeedback(feedback: tapFeedback, key: feedbackKey, action: onTap)
        .help(entry.displayTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }

    private var accessibilityLabel: String {
        if entry.appName.isEmpty || entry.displayTitle == entry.appName {
            return entry.displayTitle
        }
        return "\(entry.appName) \(entry.displayTitle)"
    }
}

/// Small bounce played on a folder icon when its contents change (an app was added or removed).
final class FolderPulseState: ObservableObject {
    @Published var bumped = false
    private var resetWork: DispatchWorkItem?

    func trigger() {
        resetWork?.cancel()
        withAnimation(.spring(response: 0.16, dampingFraction: 0.55)) {
            bumped = true
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) {
                self?.bumped = false
            }
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    deinit {
        resetWork?.cancel()
    }
}

struct FolderIconView: View {
    // Observes the model directly: a folder icon lives inside tiles whose parent re-renders on
    // unrelated grid changes, and SwiftUI otherwise skips this view when its `let` inputs are
    // unchanged, leaving the header/shelf preview stale after a rename or icon change.
    @ObservedObject var model: AppModel
    let folderID: UUID
    let size: CGFloat
    @StateObject private var pulse = FolderPulseState()

    var body: some View {
        let folder = model.config.library.folders[folderID]
        let appIDs = folder?.appIDs ?? []
        let previews = Array(appIDs.prefix(4))
        let customIcon = folder?.icon.flatMap { FolderIconAvailability.resolve($0) }
        let radius = size * 0.225
        ZStack {
            if let customIcon {
                customIconContent(customIcon, radius: radius)
            } else {
                defaultContent(previews: previews, radius: radius)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(pulse.bumped ? 1.07 : 1)
        .onChange(of: appIDs) { _, _ in
            pulse.trigger()
        }
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    /// Automatic icon: an opaque gradient (not `.ultraThinMaterial`, whose live blur forces the
    /// compositor to re-blur inside every folder tile during scroll and cuts frame rate) holding
    /// a 2 x 2 preview of the folder's first apps.
    @ViewBuilder
    private func defaultContent(previews: [String], radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.84), Color.white.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.05))
        if previews.isEmpty {
            Image(systemName: "folder.fill")
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(Color.accentColor)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)], spacing: 3) {
                ForEach(previews, id: \.self) { appID in
                    Group {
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
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .padding(size * 0.12)
            .animation(PanelMotion.contentSwap, value: previews)
        }
    }

    @ViewBuilder
    private func customIconContent(_ icon: FolderIcon, radius: CGFloat) -> some View {
        switch icon.kind {
        case .symbol:
            let color = Color(hex: FolderIconCatalog.colorHex(icon.color))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(color)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            Image(systemName: icon.value)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        case .emoji:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.86), Color.white.opacity(0.60)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            Text(icon.value)
                .font(.system(size: size * 0.52))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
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
        LaunchDockDragPayload.provider(for: marker)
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
        info.hasItemsConforming(to: [LaunchDockDragPayload.contentType])
    }

    func dropEntered(info: DropInfo) {
        if let source = dragState.sourceIndex, source == targetIndex {
            dragState.hover(nil)
            return
        }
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
        guard let provider = info.itemProviders(for: [LaunchDockDragPayload.contentType]).first else { return false }
        LaunchDockDragPayload.load(from: provider) { payload in
            onExternalPayload(payload, targetIndex)
        }
        return true
    }
}

struct StripDropDelegate: DropDelegate {
    let dragState: PinDragState
    let onPinDrop: (Int?) -> Void
    let onExternalPayload: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [LaunchDockDragPayload.contentType])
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
        guard let provider = info.itemProviders(for: [LaunchDockDragPayload.contentType]).first else { return false }
        LaunchDockDragPayload.load(from: provider) { payload in
            onExternalPayload(payload)
        }
        return true
    }
}

/// Stable identity for a pinned strip cell so SwiftUI can animate the specific item being
/// removed/reordered instead of every cell shifting identity by position. Duplicate legacy
/// entries (or repeated spacers) get an occurrence suffix to keep ids unique.
struct PinnedStripEntry: Identifiable {
    let id: String
    let index: Int
    let item: PinnedItem
}

func pinnedStripEntries(_ pinned: [PinnedItem]) -> [PinnedStripEntry] {
    var seen: [String: Int] = [:]
    return pinned.enumerated().map { index, item in
        let base: String
        switch item {
        case .launcher:
            base = "launcher"
        case .app(let bundleID):
            base = "app:\(bundleID)"
        case .folder(let folderID):
            base = "folder:\(folderID.uuidString)"
        case .trash:
            base = "trash"
        case .separator:
            base = "separator"
        }
        let occurrence = seen[base, default: 0]
        seen[base] = occurrence + 1
        return PinnedStripEntry(id: "\(base)#\(occurrence)", index: index, item: item)
    }
}

// MARK: - Strip item visuals

/// Separator hairline shared by the interactive strip, the drag grab slot and the magnification
/// overlay so every layer lines up pixel for pixel.
struct StripSeparatorVisual: View {
    let vertical: Bool

    var body: some View {
        Group {
            if vertical {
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
            width: vertical ? DockStripCalculator.separatorCrossLength : DockStripCalculator.separatorGrabLength,
            height: vertical ? DockStripCalculator.separatorGrabLength : DockStripCalculator.separatorCrossLength
        )
        .contentShape(Rectangle())
    }
}

func stripIndicatorAlignment(_ edge: Edge) -> Alignment {
    switch edge {
    case .left: return .trailing
    case .right: return .leading
    case .bottom: return .bottom
    case .top: return .top
    }
}

func stripIndicatorOffset(_ edge: Edge) -> CGSize {
    switch edge {
    case .left: return CGSize(width: 6, height: 0)
    case .right: return CGSize(width: -6, height: 0)
    case .bottom: return CGSize(width: 0, height: 6)
    case .top: return CGSize(width: 0, height: -6)
    }
}

struct StripRunningIndicator: View {
    let edge: Edge

    var body: some View {
        Circle()
            .fill(Color.primary.opacity(0.85))
            .frame(width: 5, height: 5)
            .offset(x: stripIndicatorOffset(edge).width, y: stripIndicatorOffset(edge).height)
            .transition(.scale(scale: 0.4).combined(with: .opacity))
            .allowsHitTesting(false)
    }
}

/// Visual body of one pinned strip cell, shared by the interactive strip and the magnification
/// overlay window so both render identical artwork at every scale.
struct StripPinnedItemContentView: View {
    let model: AppModel
    let item: PinnedItem
    let dock: DockConfig
    let onLauncher: () -> Void
    let onAppTap: (String) -> Void
    let onFolderTap: (UUID) -> Void
    let onOpenTrash: () -> Void
    /// When the magnification overlay is drawing this strip, the base tile keeps its gesture
    /// and hit area but hides only its artwork. Never put this opacity on the gesture wrapper:
    /// SwiftUI stops hit-testing an opacity-zero subtree, which silently kills left clicks.
    var hideVisuals: Bool = false
    /// Shared with the magnification overlay so a press still pulses while the base artwork is
    /// hidden and the overlay is the only visible copy of the tile.
    var tapFeedback: StripTapFeedbackModel? = nil
    var feedbackKey: String? = nil
    /// Changing this revision forces the inner tile body (badge / running indicator / folder
    /// name) to re-evaluate without changing the view identity, so bounce and press feedback
    /// keep running. Passed by the magnification overlay's hosted cell roots.
    var stateKey: String = ""

    var body: some View {
        switch item {
        case .launcher:
            let iconSize = CGFloat(dock.appearance.iconSize)
            Group {
                if hideVisuals {
                    Color.clear.frame(width: iconSize, height: iconSize)
                } else {
                    LaunchpadGlyph(size: iconSize)
                }
            }
                .contentShape(Rectangle())
                .dockTileTapFeedback(feedback: tapFeedback, key: feedbackKey, action: onLauncher)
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
                onTap: { onAppTap(appID) },
                visualHidden: hideVisuals,
                tapFeedback: tapFeedback,
                feedbackKey: feedbackKey,
                bounceEdge: dock.edge,
                stateKey: stateKey
            )
            .overlay(alignment: stripIndicatorAlignment(dock.edge)) {
                if isRunning && !hideVisuals {
                    StripRunningIndicator(edge: dock.edge)
                }
            }
            .animation(PanelMotion.indicator, value: isRunning)
        case .folder(let folderID):
            folderItem(folderID: folderID)
        case .trash:
            TrashTileView(
                model: model,
                iconSize: CGFloat(dock.appearance.iconSize),
                showLabel: dock.appearance.showLabels,
                onTap: onOpenTrash,
                visualHidden: hideVisuals,
                tapFeedback: tapFeedback,
                feedbackKey: feedbackKey,
                stateKey: stateKey
            )
        case .separator:
            let size = separatorTilePlaceholderSize(vertical: dock.edge.isVertical)
            Group {
                if hideVisuals {
                    Color.clear.frame(width: size.width, height: size.height)
                } else {
                    StripSeparatorVisual(vertical: dock.edge.isVertical)
                }
            }
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private func folderItem(folderID: UUID) -> some View {
        if let folder = model.config.library.folders[folderID] {
            let iconSize = CGFloat(dock.appearance.iconSize)
            let placeholder = folderTilePlaceholderSize(iconSize: iconSize, showLabel: dock.appearance.showLabels)
            Group {
                if hideVisuals {
                    Color.clear.frame(width: placeholder.width, height: placeholder.height)
                } else {
                    VStack(spacing: 4) {
                        FolderIconView(model: model, folderID: folderID, size: iconSize)
                        if dock.appearance.showLabels {
                            Text(folder.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.82))
                                .lineLimit(1)
                                .frame(width: iconSize + 18)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .dockTileTapFeedback(feedback: tapFeedback, key: feedbackKey) { onFolderTap(folderID) }
            .accessibilityLabel(folder.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onFolderTap(folderID) }
        }
    }
}

/// Visual body of one transient running-app strip cell, shared by the interactive strip and
/// the magnification overlay. It is always running, so its indicator dot follows the dock's
/// running-indicator setting.
struct StripTransientAppContentView: View {
    let model: AppModel
    let app: RunningAppSnapshot
    let dock: DockConfig
    let onTap: () -> Void
    var hideVisuals: Bool = false
    var tapFeedback: StripTapFeedbackModel? = nil
    var feedbackKey: String? = nil
    var stateKey: String = ""

    var body: some View {
        let showIndicator = dock.behavior.showRunningIndicators
        AppTileView(
            model: model,
            appID: app.bundleID,
            iconSize: CGFloat(dock.appearance.iconSize),
            showLabel: dock.appearance.showLabels,
            showRunningIndicator: false,
            showBadge: dock.behavior.showBadges,
            onTap: onTap,
            visualHidden: hideVisuals,
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey,
            runningApp: app,
            bounceEdge: dock.edge,
            stateKey: stateKey
        )
        .overlay(alignment: stripIndicatorAlignment(dock.edge)) {
            if showIndicator && !hideVisuals {
                StripRunningIndicator(edge: dock.edge)
            }
        }
        .animation(PanelMotion.indicator, value: showIndicator)
    }
}

// MARK: - Collapsed strip

struct DockStripLiveContent: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    @ObservedObject var presentation: PanelPresentation
    @ObservedObject var magnify: StripMagnificationModel
    /// Plain reference: only the per-cell `StripMagnifyHitTarget` wrappers observe pointer-driven
    /// layout changes. Observing it here would invalidate the whole strip body on every move
    /// (and rebuild every cell's context menu / drag modifiers), defeating the hit-layer split.
    let hits: StripMagnifyHitModel
    let tapFeedback: StripTapFeedbackModel
    let onLauncher: () -> Void
    let onAppTap: (String) -> Void
    let onFolderTap: (UUID) -> Void
    let onMinimizedWindowTap: (MinimizedWindowEntry) -> Void
    let onStripInteraction: (Bool) -> Void
    let onHoverName: (StripHoverInfo?) -> Void
    @StateObject private var dragState = PinDragState()
    @StateObject private var hover = StripHoverModel()

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var edge: Edge { dock?.edge ?? .left }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var magnifyEnabled: Bool {
        (dock?.appearance.magnification ?? 0) > 0
    }

    private var contentOriginReader: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: StripContentOriginKey.self,
                value: proxy.frame(in: .named(StripHoverModel.coordinateSpace)).origin
            )
        }
    }

    private var transientBundleIDs: [String] {
        guard let dock else { return [] }
        return model.transientRunningApps(for: dock).map { $0.bundleID }
    }

    var body: some View {
        ZStack {
            if let dock {
                let entries = pinnedStripEntries(dock.pinned)
                let transient = model.transientRunningApps(for: dock)
                let mirrored = dock.behavior.showMinimizedWindows ? model.minimizedWindows : []
                let showMirrorDivider = (!entries.isEmpty || !transient.isEmpty) && !mirrored.isEmpty
                let transientBaseIndex = entries.count
                let mirrorBaseIndex = entries.count + transient.count + (showMirrorDivider ? 1 : 0)
                let hideVisuals = magnify.baseHidden
                GeometryReader { geometry in
                    if dock.edge.isVertical {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: CGFloat(dock.appearance.spacing)) {
                                ForEach(entries) { entry in
                                    pinnedCell(entry.item, index: entry.index, dock: dock, hideVisuals: hideVisuals)
                                }
                                ForEach(Array(transient.enumerated()), id: \.element.bundleID) { item in
                                    transientCell(
                                        item.element,
                                        index: transientBaseIndex + item.offset,
                                        dock: dock,
                                        hideVisuals: hideVisuals
                                    )
                                }
                                if showMirrorDivider {
                                    mirrorDivider(dock, index: transientBaseIndex + transient.count, hideVisuals: hideVisuals)
                                }
                                ForEach(Array(mirrored.enumerated()), id: \.element.id) { item in
                                    mirroredWindowCell(
                                        item.element,
                                        dock: dock,
                                        index: mirrorBaseIndex + item.offset,
                                        hideVisuals: hideVisuals
                                    )
                                }
                            }
                            .padding(DockStripCalculator.padding)
                            .frame(
                                minWidth: geometry.size.width,
                                minHeight: geometry.size.height,
                                alignment: .center
                            )
                            .animation(PanelMotion.stripLayout, value: dock.pinned)
                            .animation(PanelMotion.stripLayout, value: transient.map { $0.bundleID })
                            .animation(PanelMotion.stripLayout, value: mirrored)
                            .background(contentOriginReader)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: CGFloat(dock.appearance.spacing)) {
                                ForEach(entries) { entry in
                                    pinnedCell(entry.item, index: entry.index, dock: dock, hideVisuals: hideVisuals)
                                }
                                ForEach(Array(transient.enumerated()), id: \.element.bundleID) { item in
                                    transientCell(
                                        item.element,
                                        index: transientBaseIndex + item.offset,
                                        dock: dock,
                                        hideVisuals: hideVisuals
                                    )
                                }
                                if showMirrorDivider {
                                    mirrorDivider(dock, index: transientBaseIndex + transient.count, hideVisuals: hideVisuals)
                                }
                                ForEach(Array(mirrored.enumerated()), id: \.element.id) { item in
                                    mirroredWindowCell(
                                        item.element,
                                        dock: dock,
                                        index: mirrorBaseIndex + item.offset,
                                        hideVisuals: hideVisuals
                                    )
                                }
                            }
                            .padding(DockStripCalculator.padding)
                            .frame(
                                minWidth: geometry.size.width,
                                minHeight: geometry.size.height,
                                alignment: .center
                            )
                            .animation(PanelMotion.stripLayout, value: dock.pinned)
                            .animation(PanelMotion.stripLayout, value: transient.map { $0.bundleID })
                            .animation(PanelMotion.stripLayout, value: mirrored)
                            .background(contentOriginReader)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onPreferenceChange(StripCellFramesKey.self) { frames in
            hover.updateFrames(frames)
        }
        .onPreferenceChange(StripContentOriginKey.self) { origin in
            magnify.setContentOrigin(origin, vertical: edge.isVertical)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                guard magnifyEnabled, presentation.isShown, dragState.sourceIndex == nil else { return }
                let rootAlong = edge.isVertical ? location.y : location.x
                let origin = magnify.contentOrigin
                let originAlong = edge.isVertical ? origin.y : origin.x
                magnify.hover(rootAlong: rootAlong, originAlong: originAlong, reduceMotion: reduceMotion)
            case .ended:
                magnify.leave(reduceMotion: reduceMotion)
            }
        }
        .onDrop(
            of: [LaunchDockDragPayload.contentType],
            delegate: StripDropDelegate(
                dragState: dragState,
                onPinDrop: { source in handlePinDropAtEnd(source) },
                onExternalPayload: { payload in handleStripExternalDrop(payload) }
            )
        )
        .onAppear {
            dragState.onActiveChange = { active in
                if active { magnify.reset() }
                onStripInteraction(active)
            }
            hover.onChange = onHoverName
        }
        .onDisappear {
            dragState.end()
            hover.reset()
            magnify.reset()
        }
        .onChange(of: dock) { _, _ in
            magnify.reset()
        }
        .onChange(of: magnifyEnabled) { _, enabled in
            if !enabled { magnify.reset() }
        }
        .onChange(of: presentation.isShown) { _, shown in
            if !shown { magnify.reset() }
        }
        .onChange(of: model.minimizedWindows.count) { _, _ in
            magnify.reset()
        }
        .onChange(of: transientBundleIDs) { _, _ in
            magnify.reset()
        }
    }

    // MARK: Transient running apps

    private func transientCell(
        _ app: RunningAppSnapshot,
        index: Int,
        dock: DockConfig,
        hideVisuals: Bool
    ) -> some View {
        let feedbackKey = "run-\(app.bundleID)"
        let cell = StripTransientAppContentView(
            model: model,
            app: app,
            dock: dock,
            onTap: { onAppTap(app.bundleID) },
            hideVisuals: hideVisuals,
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey
        )
        .contentShape(Rectangle())
        .contextMenu {
            transientContextMenu(for: app)
        }
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.72).combined(with: .opacity),
                removal: .scale(scale: 0.55).combined(with: .opacity)
            )
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StripCellFramesKey.self,
                    value: [feedbackKey: proxy.frame(in: .named(StripHoverModel.coordinateSpace))]
                )
            }
        )
        .onHover { inside in
            guard !dock.appearance.showLabels else { return }
            if inside {
                hover.enter(key: feedbackKey, name: model.displayName(forRunning: app))
            } else {
                hover.exit(key: feedbackKey)
            }
        }
        return StripMagnifyHitTarget(hits: hits, index: index, edge: dock.edge, content: cell)
    }

    @ViewBuilder
    private func transientContextMenu(for app: RunningAppSnapshot) -> some View {
        let hasPinOption = model.config.library.apps[app.bundleID].map { !$0.isMissing } ?? false
        let hasAppMenu = model.canShowAppMenu(for: app.bundleID)
        if hasPinOption {
            Button(L10n.t(.pinToDock)) {
                withAnimation(PanelMotion.stripLayout) {
                    model.pinAppToDock(appID: app.bundleID, displayUUID: displayUUID, dockID: dockID)
                }
            }
        }
        if hasAppMenu {
            RunningAppMenuSubmenu(model: model, appID: app.bundleID)
        }
        if hasPinOption || hasAppMenu {
            Divider()
        }
        let manageable = SystemApps.supportsHideQuit(app.bundleID)
        Button(L10n.t(.contextHide)) { _ = model.hideApp(app.bundleID) }
            .disabled(!manageable)
        Button(L10n.t(.contextQuit)) { _ = model.quitApp(app.bundleID) }
            .disabled(!manageable)
    }

    // MARK: Pinned cells

    private func pinnedCell(
        _ item: PinnedItem,
        index: Int,
        dock: DockConfig,
        hideVisuals: Bool
    ) -> some View {
        let cell = content(item, dock: dock, hideVisuals: hideVisuals, feedbackKey: "pin-\(index)")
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
        let interactive = Group {
            if item == .separator {
                cell
                    .onDrag({
                        dragState.begin(at: index)
                        return PinnedDragType.makeProvider()
                    }, preview: {
                        separatorDragPreview(dock)
                    })
            } else if hideVisuals {
                // While magnified the base cell's artwork is hidden (the overlay draws it), so
                // give the drag a visible preview of the normal, unscaled tile.
                cell.onDrag({
                    dragState.begin(at: index)
                    return PinnedDragType.makeProvider()
                }, preview: {
                    StripPinnedItemContentView(
                        model: model,
                        item: item,
                        dock: dock,
                        onLauncher: onLauncher,
                        onAppTap: onAppTap,
                        onFolderTap: onFolderTap,
                        onOpenTrash: { model.openTrash() }
                    )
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
            of: [LaunchDockDragPayload.contentType],
            delegate: PinItemDropDelegate(
                targetIndex: index,
                dragState: dragState,
                onReorder: { source, target in
                    withAnimation(PanelMotion.stripLayout) {
                        model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: target)
                    }
                },
                onExternalPayload: { payload, target in
                    handleExternalDrop(payload, at: target, targetItem: item)
                }
            )
        )
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.72).combined(with: .opacity),
                removal: .scale(scale: 0.55).combined(with: .opacity)
            )
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StripCellFramesKey.self,
                    value: [hoverKey(index: index): proxy.frame(in: .named(StripHoverModel.coordinateSpace))]
                )
            }
        )
        .onHover { inside in
            guard let name = hoverName(for: item, dock: dock) else { return }
            if inside {
                hover.enter(key: hoverKey(index: index), name: name)
            } else {
                hover.exit(key: hoverKey(index: index))
            }
        }
        // The hit target applies the magnification transform on top of the whole cell (drag,
        // context menu, hover and drop modifiers included) so interaction areas follow the
        // enlarged tiles drawn by the AppKit overlay.
        return StripMagnifyHitTarget(hits: hits, index: index, edge: dock.edge, content: interactive)
    }

    private func hoverKey(index: Int) -> String { "pin-\(index)" }

    /// Only strip icons whose names are not already printed underneath show a hover bubble.
    private func hoverName(for item: PinnedItem, dock: DockConfig) -> String? {
        guard !dock.appearance.showLabels else { return nil }
        switch item {
        case .launcher:
            return L10n.t(.launchpad)
        case .app(let appID):
            guard let app = model.config.library.apps[appID] else { return nil }
            return app.name
        case .folder(let folderID):
            return model.config.library.folders[folderID]?.name ?? L10n.t(.folder)
        case .trash:
            return L10n.t(.trash)
        case .separator:
            return nil
        }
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
            // The Launchpad entry is the strip's primary launcher surface and cannot be
            // unpinned; offer Settings here instead so it is reachable without opening the panel.
            Button(L10n.t(.contextOpenLaunchpad)) { onLauncher() }
            Divider()
            Button(L10n.t(.menuSettings)) { model.onOpenSettings?() }
        case .separator:
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .folder(let folderID):
            Button(L10n.t(.contextOpenFolder)) { onFolderTap(folderID) }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .trash:
            Button(L10n.t(.contextOpenTrash)) { model.openTrash() }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        case .app(let appID):
            let manageable = model.isRunning(appID) && SystemApps.supportsHideQuit(appID)
            Button(L10n.t(.contextOpen)) { model.launchApp(appID) }
            if model.canShowAppMenu(for: appID) {
                RunningAppMenuSubmenu(model: model, appID: appID)
            }
            Divider()
            Button(L10n.t(.contextHide)) { model.hideApp(appID) }
                .disabled(!manageable)
            Button(L10n.t(.contextQuit)) { model.quitApp(appID) }
                .disabled(!manageable)
            Divider()
            Button(L10n.t(.contextUnpin)) { unpin(at: index) }
        }
    }

    private func unpin(at index: Int) {
        withAnimation(PanelMotion.stripLayout) {
            model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
        }
    }

    private func handlePinDropAtEnd(_ source: Int?) {
        guard let source, let dock else { return }
        let last = dock.pinned.count - 1
        guard last >= 0, source != last else { return }
        withAnimation(PanelMotion.stripLayout) {
            model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: last)
        }
    }

    // MARK: Mirrored minimized windows

    /// Decorative hairline separating pinned items from transient mirrored windows. Its extent
    /// matches the draggable separator's grab slot so the strip metrics stay in sync.
    private func mirrorDivider(
        _ dock: DockConfig,
        index: Int,
        hideVisuals: Bool
    ) -> some View {
        StripMagnifyHitTarget(
            hits: hits,
            index: index,
            edge: dock.edge,
            content: StripSeparatorVisual(vertical: dock.edge.isVertical)
                .opacity(hideVisuals ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        )
    }

    private func mirroredWindowCell(
        _ entry: MinimizedWindowEntry,
        dock: DockConfig,
        index: Int,
        hideVisuals: Bool
    ) -> some View {
        StripMagnifyHitTarget(
            hits: hits,
            index: index,
            edge: dock.edge,
            content: MinimizedWindowTileView(
                model: model,
                entry: entry,
                iconSize: CGFloat(dock.appearance.iconSize),
                showLabel: dock.appearance.showLabels,
                onTap: { onMinimizedWindowTap(entry) },
                visualHidden: hideVisuals,
                tapFeedback: tapFeedback,
                feedbackKey: "window-\(entry.id)"
            )
            .transition(
                .asymmetric(
                    insertion: .scale(scale: 0.72).combined(with: .opacity),
                    removal: .scale(scale: 0.55).combined(with: .opacity)
                )
            )
        )
    }

    private func handleExternalDrop(_ payload: String, at index: Int, targetItem: PinnedItem) {
        withAnimation(PanelMotion.stripLayout) {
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
            } else if DragPayload.isTrash(payload) {
                model.insertPin(item: .trash, at: index, displayUUID: displayUUID, dockID: dockID)
            }
        }
    }

    private func handleStripExternalDrop(_ payload: String) {
        withAnimation(PanelMotion.stripLayout) {
            if let parsed = DragPayload.parseApp(payload) {
                model.pinAppToDock(appID: parsed.appID, displayUUID: displayUUID, dockID: dockID)
            } else if let folderID = DragPayload.parseFolder(payload) {
                model.pinFolderToDock(folderID: folderID, displayUUID: displayUUID, dockID: dockID)
            } else if DragPayload.isTrash(payload) {
                model.pinTrashToDock(displayUUID: displayUUID, dockID: dockID)
            }
        }
    }

    @ViewBuilder
    private func content(_ item: PinnedItem, dock: DockConfig, hideVisuals: Bool, feedbackKey: String) -> some View {
        StripPinnedItemContentView(
            model: model,
            item: item,
            dock: dock,
            onLauncher: onLauncher,
            onAppTap: onAppTap,
            onFolderTap: onFolderTap,
            onOpenTrash: { model.openTrash() },
            hideVisuals: hideVisuals,
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey
        )
    }
}

/// Interactive collapsed strip hosted at the pill's base frame. The pill itself stays clipped to
/// its rounded shape; pointer magnification draws oversized cells in a separate click-through
/// overlay window (owned by `DockInstance`), so tiles can grow past the pill without making the
/// strip window swallow clicks outside it.
struct DockStripView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let presentation: PanelPresentation
    let magnify: StripMagnificationModel
    let hits: StripMagnifyHitModel
    let tapFeedback: StripTapFeedbackModel
    let onLauncher: () -> Void
    let onAppTap: (String) -> Void
    let onFolderTap: (UUID) -> Void
    let onMinimizedWindowTap: (MinimizedWindowEntry) -> Void
    let onStripInteraction: (Bool) -> Void
    let onHoverName: (StripHoverInfo?) -> Void

    private var edge: Edge {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })?.edge ?? .left
    }

    private var stripShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DockStripCalculator.cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            DockStripLiveContent(
                model: model,
                displayUUID: displayUUID,
                dockID: dockID,
                presentation: presentation,
                magnify: magnify,
                hits: hits,
                tapFeedback: tapFeedback,
                onLauncher: onLauncher,
                onAppTap: onAppTap,
                onFolderTap: onFolderTap,
                onMinimizedWindowTap: onMinimizedWindowTap,
                onStripInteraction: onStripInteraction,
                onHoverName: onHoverName
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: StripHoverModel.coordinateSpace)
        .launchDockGlassSurface(in: stripShape)
        .clipShape(stripShape)
        .overlay(
            stripShape
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .panelPresence(
            presentation,
            edge: edge,
            slideDistance: 28,
            hiddenScale: 0.96,
            show: PanelMotion.stripShow,
            hide: PanelMotion.stripHide
        )
    }
}

// MARK: - Launchpad grid drag & drop

enum LibraryDragMarker: Equatable {
    case none
    case insert(index: Int)
    case focus(tileIndex: Int, folderTarget: Bool)
}

/// Marker state observed only by the lightweight drop overlay so high-frequency pointer updates
/// during a drag never invalidate the whole launchpad panel/grid.
final class LibraryDropMarkerState: ObservableObject {
    @Published var marker: LibraryDragMarker = .none
}

/// Tracks the in-flight library drag (payload + mouse-up cleanup). Only `isDragging` is
/// published (for the top pin drop zone); high-frequency markers stay in `LibraryDropMarkerState`.
final class LibraryDropCoordinator: ObservableObject {
    let marker = LibraryDropMarkerState()
    @Published private(set) var isDragging = false
    var payload: String?
    private var releaseTimer: Timer?
    private var releasedAt: Date?

    func begin(payload: String) {
        self.payload = payload
        releasedAt = nil
        if marker.marker != .none { marker.marker = .none }
        if !isDragging { isDragging = true }
        startReleaseWatch()
    }

    func update(_ markerValue: LibraryDragMarker) {
        if marker.marker != markerValue { marker.marker = markerValue }
    }

    func end() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        releasedAt = nil
        payload = nil
        if marker.marker != .none { marker.marker = .none }
        if isDragging { isDragging = false }
    }

    /// Clears state if a drag ends outside the grid; the short grace period lets `performDrop`
    /// run before the timer resets the payload.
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

private func libraryDragKind(from payload: String) -> LibraryDragKind? {
    if let parsed = DragPayload.parseApp(payload) {
        return .app(appID: parsed.appID, sourceFolder: parsed.sourceFolder)
    }
    if let folderID = DragPayload.parseFolder(payload) {
        return .folder(folderID: folderID)
    }
    return nil
}

struct LibraryGridDropDelegate: DropDelegate {
    let model: AppModel
    let coordinator: LibraryDropCoordinator
    let metrics: LaunchpadGridMetrics
    let containerWidth: CGFloat
    let verticalInset: CGFloat
    /// Visible grid nodes (apps pinned to the top bar are filtered out).
    let nodes: [FlatLibraryNode]
    /// Full library order, used to convert a visible-grid insertion boundary into a library one.
    let fullNodes: [FlatLibraryNode]

    private func mappedForLibrary(_ resolution: LibraryDropResolution) -> LibraryDropResolution {
        guard case .insert(let index) = resolution else { return resolution }
        if index < nodes.count,
           let fullIndex = fullNodes.firstIndex(where: { $0.node == nodes[index].node }) {
            return .insert(flatIndex: fullIndex)
        }
        return .insert(flatIndex: fullNodes.count)
    }

    private var geometry: LibraryGridGeometry {
        LibraryGridGeometry(metrics: metrics, containerWidth: containerWidth, verticalInset: verticalInset)
    }

    private func marker(for resolution: LibraryDropResolution) -> LibraryDragMarker {
        switch resolution {
        case .none:
            return .none
        case .insert(let index):
            return .insert(index: index)
        case .combineWithApp(let appID):
            guard let tile = nodes.firstIndex(where: { $0.node == .app(appID) }) else { return .none }
            return .focus(tileIndex: tile, folderTarget: false)
        case .addToFolder(let folderID):
            guard let tile = nodes.firstIndex(where: { $0.node == .folder(folderID) }) else { return .none }
            return .focus(tileIndex: tile, folderTarget: true)
        }
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [LaunchDockDragPayload.contentType])
    }

    func dropEntered(info: DropInfo) {
        _ = dropUpdated(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let location = info.location
        if let payload = coordinator.payload, let kind = libraryDragKind(from: payload) {
            let resolution = geometry.resolve(location: location, nodes: nodes, dragged: kind)
            coordinator.update(marker(for: resolution))
        } else {
            coordinator.update(.insert(index: geometry.insertionIndex(at: location, itemCount: nodes.count)))
        }
        return DropProposal(operation: coordinator.payload != nil ? .move : .copy)
    }

    func dropExited(info: DropInfo) {
        coordinator.update(.none)
    }

    func performDrop(info: DropInfo) -> Bool {
        let location = info.location
        if let payload = coordinator.payload {
            let result: LibraryDropResolution
            if let kind = libraryDragKind(from: payload) {
                result = geometry.resolve(location: location, nodes: nodes, dragged: kind)
            } else {
                result = .insert(flatIndex: geometry.insertionIndex(at: location, itemCount: nodes.count))
            }
            coordinator.end()
            guard result != .none else { return true }
            let mapped = mappedForLibrary(result)
            withAnimation(PanelMotion.libraryLayout) {
                model.handleLibraryDrop(payload: payload, resolution: mapped)
            }
            return true
        }

        guard let provider = info.itemProviders(for: [LaunchDockDragPayload.contentType]).first else {
            coordinator.end()
            return false
        }
        coordinator.update(.none)
        let model = self.model
        let nodesSnapshot = self.nodes
        let fullNodesSnapshot = self.fullNodes
        let geometrySnapshot = self.geometry
        LaunchDockDragPayload.load(from: provider) { payload in
            let result: LibraryDropResolution
            if let kind = libraryDragKind(from: payload) {
                result = geometrySnapshot.resolve(location: location, nodes: nodesSnapshot, dragged: kind)
            } else {
                result = .insert(flatIndex: geometrySnapshot.insertionIndex(at: location, itemCount: nodesSnapshot.count))
            }
            let mapped: LibraryDropResolution
            if case .insert(let index) = result {
                if index < nodesSnapshot.count,
                   let fullIndex = fullNodesSnapshot.firstIndex(where: { $0.node == nodesSnapshot[index].node }) {
                    mapped = .insert(flatIndex: fullIndex)
                } else {
                    mapped = .insert(flatIndex: fullNodesSnapshot.count)
                }
            } else {
                mapped = result
            }
            withAnimation(PanelMotion.libraryLayout) {
                model.handleLibraryDrop(payload: payload, resolution: mapped)
            }
        }
        return true
    }
}

/// Draws the insertion caret or the highlighted folder/merge target over the grid without
/// disturbing tile layout.
struct LibraryDropOverlay: View {
    @ObservedObject var markerState: LibraryDropMarkerState
    let nodes: [FlatLibraryNode]
    let metrics: LaunchpadGridMetrics
    let containerWidth: CGFloat
    let verticalInset: CGFloat

    var body: some View {
        let geometry = LibraryGridGeometry(
            metrics: metrics,
            containerWidth: containerWidth,
            verticalInset: verticalInset
        )
        ZStack(alignment: .topLeading) {
            switch markerState.marker {
            case .none:
                EmptyView()
            case .insert(let index):
                let point = insertionPoint(index: index, geometry: geometry)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: min(64, metrics.tileHeight - 12))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.65), lineWidth: 0.5))
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 3, x: 0, y: 1)
                    .position(x: point.x, y: point.y)
                    .transition(.opacity)
            case .focus(let tileIndex, let folderTarget):
                if tileIndex >= 0, tileIndex < nodes.count {
                    let rect = geometry.tileRect(at: tileIndex, itemCount: nodes.count)
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor.opacity(0.10))
                        Image(systemName: folderTarget ? "arrow.down.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 19, weight: .bold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .offset(x: -2, y: -2)
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.10), value: markerState.marker)
        .allowsHitTesting(false)
    }

    private func insertionPoint(index: Int, geometry: LibraryGridGeometry) -> CGPoint {
        let count = nodes.count
        guard count > 0 else { return .zero }
        if index < count {
            let rect = geometry.tileRect(at: index, itemCount: count)
            let x = max(4, rect.minX - geometry.columnSpacing / 2 - 1)
            return CGPoint(x: x, y: rect.midY)
        }
        let rect = geometry.tileRect(at: count - 1, itemCount: count)
        let x = min(max(4, rect.maxX + geometry.columnSpacing / 2 + 1), max(4, containerWidth - 4))
        return CGPoint(x: x, y: rect.midY)
    }
}

// MARK: - Launchpad panel

final class LaunchpadPanelState: ObservableObject {
    @Published var query: String = ""
    @Published var openFolderID: UUID?
    @Published var shelfDropTargeted = false
    @Published var topPinDropTargeted = false
}

struct LaunchpadPanelView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    let presentation: PanelPresentation
    let onDismiss: () -> Void

    @StateObject private var state = LaunchpadPanelState()
    @StateObject private var libraryDrag = LibraryDropCoordinator()
    @StateObject private var shelfDrag = PinDragState()
    @StateObject private var topPinDrag = PinDragState()
    @FocusState private var searchFocused: Bool

    private static let topPinnedBarHeight: CGFloat = 74
    private static let topPinnedRowSpacing: CGFloat = 8

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }
    private var edge: Edge { dock?.edge ?? .left }
    private var library: AppLibrary { model.config.library }
    private var pinnedTopApps: [String] {
        library.pinnedTopApps.filter { library.apps[$0] != nil }
    }
    /// Apps/folders in reading order for the scrolling grid, with top-pinned apps removed (they
    /// live in the fixed top bar and return to their original stack position when unpinned).
    private var flatNodes: [FlatLibraryNode] {
        let pinned = Set(pinnedTopApps)
        return LibraryOps.flattenedNodes(in: library).filter { entry in
            if case .app(let appID) = entry.node, pinned.contains(appID) { return false }
            return true
        }
    }
    private var trimmedQuery: String { state.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchEntries: [LibrarySearchEntry] {
        trimmedQuery.isEmpty
            ? []
            : LibrarySearch.searchEntries(library: library, query: trimmedQuery, trashName: L10n.t(.trash))
    }
    private var isTrashPinned: Bool { dock?.pinned.contains(.trash) ?? false }

    var body: some View {
        GeometryReader { geometry in
            let metrics = LaunchpadGridMetrics.metrics(
                for: geometry.size,
                iconSize: CGFloat(dock?.appearance.panelIconSize ?? DockAppearance.defaultPanelIconSize),
                spacing: CGFloat(dock?.appearance.panelSpacing ?? DockAppearance.defaultPanelSpacing)
            )
            VStack(spacing: LaunchpadGridMetrics.sectionSpacing) {
                header
                    .frame(height: LaunchpadGridMetrics.headerHeight)
                    .overlay {
                        if pinnedTopApps.isEmpty && libraryDrag.isDragging {
                            topPinDropPlaceholder
                                .transition(.opacity)
                        }
                    }
                    .animation(PanelMotion.quickSwap, value: libraryDrag.isDragging)
                if !pinnedTopApps.isEmpty {
                    topPinnedBar(appIDs: pinnedTopApps)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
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
                            dragCoordinator: libraryDrag,
                            edge: edge,
                            onClose: { withAnimation(PanelMotion.contentSwap) { state.openFolderID = nil } },
                            onDismiss: onDismiss
                        )
                        // Fresh rename / icon-picker state per folder even when the open folder
                        // changes without passing through the library grid.
                        .id(folderID)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.92)).combined(with: .offset(y: 8)),
                            removal: .opacity.combined(with: .scale(scale: 0.96))
                        ))
                    } else {
                        libraryContent(
                            metrics: metrics,
                            containerWidth: max(0, geometry.size.width - 2 * LaunchpadGridMetrics.horizontalPadding)
                        )
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(PanelMotion.contentSwap, value: state.openFolderID)
                .animation(PanelMotion.quickSwap, value: trimmedQuery.isEmpty)
                footer
                    .frame(height: LaunchpadGridMetrics.footerHeight)
            }
            .animation(PanelMotion.libraryLayout, value: pinnedTopApps)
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
            let count = trimmed.isEmpty
                ? 0
                : LibrarySearch.searchEntries(library: library, query: trimmed, trashName: L10n.t(.trash)).count
            model.logSearchQueryChanged(query: newValue, resultCount: count)
        }
        .onExitCommand { onDismiss() }
        .onDisappear {
            shelfDrag.end()
            topPinDrag.end()
            libraryDrag.end()
        }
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
                    if let first = searchEntries.first {
                        switch first {
                        case .app(let result):
                            model.launchApp(result.appID)
                            onDismiss()
                        case .trash:
                            openTrashImmediately()
                        }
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
            if searchEntries.isEmpty {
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
                    LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: metrics.rowSpacing) {
                        ForEach(searchEntries) { entry in
                            switch entry {
                            case .app(let result):
                                searchAppTile(result, metrics: metrics)
                            case .trash:
                                searchTrashTile(metrics: metrics)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                }
                .transition(.opacity)
            }
        }
        .animation(PanelMotion.quickSwap, value: searchEntries.isEmpty)
    }

    @ViewBuilder
    private func searchAppTile(_ result: LibrarySearchResult, metrics: LaunchpadGridMetrics) -> some View {
        VStack(spacing: 2) {
            AppTileView(
                model: model,
                appID: result.appID,
                iconSize: metrics.iconSize,
                showLabel: true,
                showRunningIndicator: true,
                showBadge: dock?.behavior.showBadges ?? false,
                onTap: {
                    launchAppWithFeedback(result.appID)
                },
                bounceEdge: edge
            )
            if let folderName = result.folderName {
                Text(folderName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: metrics.tileWidth - 8)
            }
        }
        .frame(width: metrics.tileWidth, alignment: .top)
        .contentShape(Rectangle())
        .onDrag {
            libraryDrag.begin(payload: DragPayload.app(result.appID))
            return LaunchDockDragPayload.provider(for: DragPayload.app(result.appID))
        }
        .contextMenu {
            launchpadAppContextMenu(
                model: model,
                appID: result.appID,
                onOpen: { launchAppImmediately(result.appID) }
            )
        }
    }

    private func searchTrashTile(metrics: LaunchpadGridMetrics) -> some View {
        TrashTileView(
            model: model,
            iconSize: metrics.iconSize,
            showLabel: true,
            onTap: { openTrashWithFeedback() }
        )
        .frame(width: metrics.tileWidth, alignment: .top)
        .contentShape(Rectangle())
        .onDrag {
            LaunchDockDragPayload.provider(for: DragPayload.trash())
        }
        .contextMenu {
            Button(L10n.t(.contextOpenTrash)) { openTrashImmediately() }
            Divider()
            if isTrashPinned {
                Button(L10n.t(.contextUnpin)) {
                    withAnimation(PanelMotion.libraryLayout) { unpinTrashFromDock() }
                }
            } else {
                Button(L10n.t(.pinToDock)) {
                    withAnimation(PanelMotion.libraryLayout) {
                        model.pinTrashToDock(displayUUID: displayUUID, dockID: dockID)
                    }
                }
            }
        }
    }

    private func unpinTrashFromDock() {
        guard let index = dock?.pinned.firstIndex(of: .trash) else { return }
        model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
    }

    // MARK: Library grid (continuous vertical scroll)

    private func libraryContent(metrics: LaunchpadGridMetrics, containerWidth: CGFloat) -> some View {
        let nodes = flatNodes
        let fullNodes = LibraryOps.flattenedNodes(in: library)
        let verticalInset: CGFloat = 4
        let reservedTop = pinnedTopApps.isEmpty
            ? 0
            : Self.topPinnedBarHeight + LaunchpadGridMetrics.sectionSpacing
        let minGridHeight = max(0, metrics.gridHeight - reservedTop)
        return Group {
            if nodes.isEmpty {
                if pinnedTopApps.isEmpty {
                    emptyLibraryView
                } else {
                    Color.clear
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: metrics.rowSpacing) {
                        ForEach(Array(nodes.enumerated()), id: \.element.node.libraryIdentity) { _, entry in
                            LibraryNodeTile(
                                model: model,
                                node: entry.node,
                                showBadges: dock?.behavior.showBadges ?? false,
                                metrics: metrics,
                                dragCoordinator: libraryDrag,
                                edge: edge,
                                onOpenFolder: { folderID in
                                    openFolder(folderID)
                                },
                                onLaunch: { appID in
                                    launchAppWithFeedback(appID)
                                }
                            )
                            .contextMenu {
                                switch entry.node {
                                case .app(let appID):
                                    launchpadAppContextMenu(
                                        model: model,
                                        appID: appID,
                                        onOpen: { launchAppImmediately(appID) }
                                    )
                                case .folder(let folderID):
                                    Button(L10n.t(.contextOpenFolder)) { openFolder(folderID) }
                                }
                            }
                        }
                    }
                    .padding(.vertical, verticalInset)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: minGridHeight, alignment: .top)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topLeading) {
                        LibraryDropOverlay(
                            markerState: libraryDrag.marker,
                            nodes: nodes,
                            metrics: metrics,
                            containerWidth: containerWidth,
                            verticalInset: verticalInset
                        )
                    }
                    .onDrop(
                        of: [LaunchDockDragPayload.contentType],
                        delegate: LibraryGridDropDelegate(
                            model: model,
                            coordinator: libraryDrag,
                            metrics: metrics,
                            containerWidth: containerWidth,
                            verticalInset: verticalInset,
                            nodes: nodes,
                            fullNodes: fullNodes
                        )
                    )
                    .animation(PanelMotion.libraryLayout, value: nodes)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .onDrop(of: [LaunchDockDragPayload.contentType], isTargeted: $state.shelfDropTargeted) { providers in
            if let source = shelfDrag.sourceIndex {
                shelfDrag.end()
                handleShelfDropToEnd(source)
                return true
            }
            LaunchDockDragPayload.load(from: providers) { payload in
                libraryDrag.end()
                withAnimation(PanelMotion.libraryLayout) {
                    if let parsed = DragPayload.parseApp(payload) {
                        model.pinAppToDock(appID: parsed.appID, displayUUID: displayUUID, dockID: dockID)
                    } else if let folderID = DragPayload.parseFolder(payload) {
                        model.pinFolderToDock(folderID: folderID, displayUUID: displayUUID, dockID: dockID)
                    } else if DragPayload.isTrash(payload) {
                        model.pinTrashToDock(displayUUID: displayUUID, dockID: dockID)
                    }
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
                    let entries = pinnedStripEntries(pinned)
                    HStack(spacing: 4) {
                        ForEach(entries) { entry in
                            shelfCell(entry.item, index: entry.index)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 1)
                    .animation(PanelMotion.libraryLayout, value: pinned)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)
                .transition(.opacity)
            }
        }
        .animation(PanelMotion.quickSwap, value: pinned.isEmpty)
    }

    @ViewBuilder
    private func shelfCell(_ item: PinnedItem, index: Int) -> some View {
        let cell = shelfItem(item)
            .frame(width: item == .separator ? 8 : 24, height: 24, alignment: .center)
            .contentShape(Rectangle())
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                    )
                    .opacity(shelfDrag.hoverIndex == index ? 1 : 0)
                    .animation(PanelMotion.dropHighlight, value: shelfDrag.hoverIndex)
                    .allowsHitTesting(false)
            )
        Group {
            switch item {
            case .app(let appID):
                cell.dockTileTapFeedback { launchAppWithFeedback(appID) }
            case .folder(let folderID):
                cell.dockTileTapFeedback { openFolder(folderID) }
            case .trash:
                cell.dockTileTapFeedback { openTrashWithFeedback() }
            case .launcher, .separator:
                cell
            }
        }
        .onDrag {
            shelfDrag.begin(at: index)
            return PinnedDragType.makeProvider()
        }
        .contextMenu {
            shelfContextMenu(for: item, at: index)
        }
        .onDrop(
            of: [LaunchDockDragPayload.contentType],
            delegate: PinItemDropDelegate(
                targetIndex: index,
                dragState: shelfDrag,
                onReorder: { source, target in
                    withAnimation(PanelMotion.libraryLayout) {
                        model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: target)
                    }
                },
                onExternalPayload: { payload, target in
                    handleShelfExternalDrop(payload: payload, at: target, targetItem: item)
                }
            )
        )
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.72).combined(with: .opacity),
                removal: .scale(scale: 0.55).combined(with: .opacity)
            )
        )
    }

    @ViewBuilder
    private func shelfContextMenu(for item: PinnedItem, at index: Int) -> some View {
        switch item {
        case .launcher:
            // Same rule as the collapsed strip: the Launchpad entry stays pinned; offer Settings.
            Button(L10n.t(.menuSettings)) {
                onDismiss()
                DispatchQueue.main.async { model.onOpenSettings?() }
            }
        case .separator:
            Button(L10n.t(.contextUnpin)) { unpinShelf(at: index) }
        case .trash:
            Button(L10n.t(.contextOpenTrash)) { openTrashImmediately() }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpinShelf(at: index) }
        case .folder(let folderID):
            Button(L10n.t(.contextOpenFolder)) { openFolder(folderID) }
            Divider()
            Button(L10n.t(.contextUnpin)) { unpinShelf(at: index) }
        case .app(let appID):
            launchpadAppContextMenu(
                model: model,
                appID: appID,
                onOpen: { launchAppImmediately(appID) }
            )
            Divider()
            Button(L10n.t(.contextUnpin)) { unpinShelf(at: index) }
        }
    }

    private func unpinShelf(at index: Int) {
        withAnimation(PanelMotion.libraryLayout) {
            model.removePin(displayUUID: displayUUID, dockID: dockID, at: index)
        }
    }

    private func handleShelfExternalDrop(payload: String, at index: Int, targetItem: PinnedItem) {
        libraryDrag.end()
        withAnimation(PanelMotion.libraryLayout) {
            if let parsed = DragPayload.parseApp(payload) {
                if case .folder(let folderID) = targetItem {
                    model.dropAppOnPinnedFolder(payload: payload, folderID: folderID)
                } else {
                    model.insertPin(item: .app(parsed.appID), at: index, displayUUID: displayUUID, dockID: dockID)
                }
            } else if let folderID = DragPayload.parseFolder(payload) {
                model.insertPin(item: .folder(folderID), at: index, displayUUID: displayUUID, dockID: dockID)
            } else if DragPayload.isTrash(payload) {
                model.insertPin(item: .trash, at: index, displayUUID: displayUUID, dockID: dockID)
            }
        }
    }

    private func handleShelfDropToEnd(_ source: Int) {
        guard let dock else { return }
        let last = dock.pinned.count - 1
        guard last >= 0, source != last else { return }
        withAnimation(PanelMotion.libraryLayout) {
            model.movePin(displayUUID: displayUUID, dockID: dockID, from: source, to: last)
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
            FolderIconView(model: model, folderID: folderID, size: 22)
                .frame(width: 22, height: 22)
                .help(library.folders[folderID]?.name ?? L10n.t(.folder))
        case .trash:
            Image(nsImage: model.trashIcon())
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .help(L10n.t(.trash))
        case .separator:
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.primary.opacity(0.30))
                .frame(width: 1.5, height: 18)
                .padding(.horizontal, 3)
        }
    }

    // MARK: Top pinned apps

    private func topPinnedBar(appIDs: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(appIDs.enumerated()), id: \.element) { index, appID in
                    topPinnedCell(appID, index: index)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Self.topPinnedBarHeight)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(state.topPinDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    state.topPinDropTargeted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.10),
                    style: StrokeStyle(lineWidth: state.topPinDropTargeted ? 1.5 : 1, dash: state.topPinDropTargeted ? [] : [4, 3])
                )
                .allowsHitTesting(false)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDrop(of: [LaunchDockDragPayload.contentType], isTargeted: $state.topPinDropTargeted) { providers in
            handleTopPinContainerDrop(providers)
        }
        .animation(PanelMotion.dropHighlight, value: state.topPinDropTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t(.contextPinToTop))
    }

    private func topPinnedCell(_ appID: String, index: Int) -> some View {
        AppTileView(
            model: model,
            appID: appID,
            iconSize: 44,
            showLabel: true,
            showRunningIndicator: true,
            showBadge: dock?.behavior.showBadges ?? false,
            onTap: { launchAppWithFeedback(appID) },
            bounceEdge: edge
        )
        .frame(width: 88, alignment: .top)
        .contentShape(Rectangle())
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 2)
                )
                .opacity(topPinDrag.hoverIndex == index ? 1 : 0)
                .animation(PanelMotion.dropHighlight, value: topPinDrag.hoverIndex)
                .allowsHitTesting(false)
        )
        .onDrag {
            topPinDrag.begin(at: index)
            libraryDrag.begin(payload: DragPayload.app(appID))
            return PinnedDragType.makeProvider()
        }
        .contextMenu {
            launchpadAppContextMenu(
                model: model,
                appID: appID,
                onOpen: { launchAppImmediately(appID) }
            )
        }
        .onDrop(
            of: [LaunchDockDragPayload.contentType],
            delegate: PinItemDropDelegate(
                targetIndex: index,
                dragState: topPinDrag,
                onReorder: { source, target in
                    libraryDrag.end()
                    withAnimation(PanelMotion.libraryLayout) {
                        model.moveTopPin(from: source, to: target)
                    }
                },
                onExternalPayload: { payload, target in
                    handleTopPinPayload(payload, at: target)
                }
            )
        )
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.78).combined(with: .opacity),
                removal: .scale(scale: 0.68).combined(with: .opacity)
            )
        )
    }

    private var topPinDropPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(state.topPinDropTargeted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
            Image(systemName: "pin.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(state.topPinDropTargeted ? Color.accentColor : Color.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    state.topPinDropTargeted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.18),
                    style: StrokeStyle(lineWidth: state.topPinDropTargeted ? 1.5 : 1, dash: state.topPinDropTargeted ? [] : [4, 3])
                )
                .allowsHitTesting(false)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onDrop(of: [LaunchDockDragPayload.contentType], isTargeted: $state.topPinDropTargeted) { providers in
            handleTopPinContainerDrop(providers)
        }
        .animation(PanelMotion.dropHighlight, value: state.topPinDropTargeted)
        .accessibilityLabel(L10n.t(.contextPinToTop))
    }

    private func handleTopPinPayload(_ payload: String, at index: Int) {
        libraryDrag.end()
        guard let parsed = DragPayload.parseApp(payload) else { return }
        withAnimation(PanelMotion.libraryLayout) {
            model.insertTopPin(appID: parsed.appID, at: index)
        }
    }

    private func handleTopPinContainerDrop(_ providers: [NSItemProvider]) -> Bool {
        if let source = topPinDrag.sourceIndex {
            topPinDrag.end()
            libraryDrag.end()
            let last = pinnedTopApps.count - 1
            guard last >= 0, source != last else { return true }
            withAnimation(PanelMotion.libraryLayout) {
                model.moveTopPin(from: source, to: last)
            }
            return true
        }
        let insertionIndex = pinnedTopApps.count
        LaunchDockDragPayload.load(from: providers) { payload in
            handleTopPinPayload(payload, at: insertionIndex)
        }
        return true
    }

    // MARK: Helpers

    private func openFolder(_ folderID: UUID) {
        withAnimation(PanelMotion.contentSwap) { state.openFolderID = folderID }
    }

    /// Launches after the tile's press pulse has had time to play; the panel dismisses together
    /// with the launch so the click is visibly acknowledged.
    private func launchAppWithFeedback(_ appID: String) {
        let model = self.model
        let dismiss = self.onDismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + PanelMotion.launchTapDelay) {
            model.launchApp(appID)
            dismiss()
        }
    }

    /// Context-menu launch: no press pulse, so open immediately.
    private func launchAppImmediately(_ appID: String) {
        model.launchApp(appID)
        onDismiss()
    }

    private func openTrashWithFeedback() {
        let model = self.model
        let dismiss = self.onDismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + PanelMotion.launchTapDelay) {
            model.openTrash()
            dismiss()
        }
    }

    /// Context-menu Trash action: no press pulse, so open immediately.
    private func openTrashImmediately() {
        model.openTrash()
        onDismiss()
    }

    private func applyPendingFolderIfNeeded() {
        if let folderID = model.takePendingOpenFolder(), model.config.library.folders[folderID] != nil {
            state.query = ""
            state.openFolderID = folderID
        }
    }
}

// MARK: - Library node tile

extension LibraryNode {
    /// Stable identity across reorders/insertions so SwiftUI animates the right tile.
    var libraryIdentity: String {
        switch self {
        case .app(let appID):
            return "app:\(appID)"
        case .folder(let folderID):
            return "folder:\(folderID.uuidString)"
        }
    }
}

struct LibraryNodeTile: View {
    let model: AppModel
    let node: LibraryNode
    let showBadges: Bool
    let metrics: LaunchpadGridMetrics
    let dragCoordinator: LibraryDropCoordinator
    /// Panel edge, so a launching app's tile bounces away from the screen edge.
    let edge: Edge
    let onOpenFolder: (UUID) -> Void
    let onLaunch: (String) -> Void

    var body: some View {
        Group {
            switch node {
            case .app(let appID):
                AppTileView(
                    model: model,
                    appID: appID,
                    iconSize: metrics.iconSize,
                    showLabel: true,
                    showRunningIndicator: true,
                    showBadge: showBadges,
                    onTap: { onLaunch(appID) },
                    bounceEdge: edge
                )
                .onDrag {
                    dragCoordinator.begin(payload: DragPayload.app(appID))
                    return LaunchDockDragPayload.provider(for: DragPayload.app(appID))
                }
            case .folder(let folderID):
                if let folder = model.config.library.folders[folderID] {
                    VStack(spacing: 6) {
                        FolderIconView(model: model, folderID: folderID, size: metrics.iconSize)
                        Text(folder.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: metrics.tileWidth - 4)
                    }
                    .contentShape(Rectangle())
                    .dockTileTapFeedback { onOpenFolder(folderID) }
                    .accessibilityLabel(folder.name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onOpenFolder(folderID) }
                    .onDrag {
                        dragCoordinator.begin(payload: DragPayload.folder(folderID))
                        return LaunchDockDragPayload.provider(for: DragPayload.folder(folderID))
                    }
                }
            }
        }
        .frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .top)
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.82).combined(with: .opacity),
                removal: .scale(scale: 0.72).combined(with: .opacity)
            )
        )
    }
}

// MARK: - Folder overlay

final class FolderOverlayState: ObservableObject {
    @Published var dropTargeted = false
    @Published var isEditingName = false
    @Published var nameDraft = ""
    @Published var showIconPicker = false
    @Published var iconTab: FolderIconPickerTab = .symbol
    @Published var colorID: String = FolderIconCatalog.defaultColorID
}

struct FolderOverlayView: View {
    @ObservedObject var model: AppModel
    let folderID: UUID
    let showBadges: Bool
    let metrics: LaunchpadGridMetrics
    let dragCoordinator: LibraryDropCoordinator
    /// Panel edge, so a launching app's tile bounces away from the screen edge.
    let edge: Edge
    let onClose: () -> Void
    let onDismiss: () -> Void
    @StateObject private var state = FolderOverlayState()
    @FocusState private var nameFocused: Bool

    var body: some View {
        let folder = model.config.library.folders[folderID]
        let appIDs = folder?.appIDs ?? []
        VStack(spacing: 12) {
            header(folder: folder)

            ZStack {
                VStack(spacing: 12) {
                    appGrid(appIDs: appIDs)
                    dragOutHint
                }

                if state.showIconPicker {
                    Color.black.opacity(0.07)
                        .contentShape(Rectangle())
                        .onTapGesture { closeIconPicker() }
                        .transition(.opacity)
                    FolderIconPickerCard(
                        model: model,
                        state: state,
                        folderID: folderID,
                        onClose: { closeIconPicker() }
                    )
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .animation(PanelMotion.quickSwap, value: state.showIconPicker)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            syncEscapeInterceptor()
        }
        .onChange(of: state.isEditingName) { _, editing in
            if !editing { nameFocused = false }
            syncEscapeInterceptor()
        }
        .onChange(of: state.showIconPicker) { _, _ in
            syncEscapeInterceptor()
        }
        .onDisappear {
            dragCoordinator.end()
            model.panelEscapeInterceptor = nil
        }
    }

    // MARK: Header

    /// Full header when it fits; otherwise a compact variant (chevron-only Back, no preview
    /// tile) so narrow drawers and long folder names never collapse the controls.
    private func header(folder: AppFolder?) -> some View {
        ViewThatFits(in: .horizontal) {
            headerRow(folder: folder, compact: false)
            headerRow(folder: folder, compact: true)
        }
    }

    private func headerRow(folder: AppFolder?, compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            Button(action: onClose) {
                Group {
                    if compact {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L10n.t(.back))
                                .font(.system(size: 13, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(DockPressStyle())
            .accessibilityLabel(L10n.t(.back))

            if !compact {
                FolderIconView(model: model, folderID: folderID, size: 28)
            }

            if state.isEditingName {
                nameField
            } else {
                Text(folder?.name ?? L10n.t(.folder))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginNameEdit() }

                Button(action: beginNameEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                }
                .buttonStyle(DockPressStyle())
                .help(L10n.t(.renameFolder))
                .accessibilityLabel(L10n.t(.renameFolder))
            }

            Button(action: toggleIconPicker) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.showIconPicker ? Color.white : Color.primary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(
                            state.showIconPicker
                                ? Color.accentColor
                                : Color.primary.opacity(0.06)
                        )
                    )
                    .overlay(
                        Circle().strokeBorder(
                            state.showIconPicker
                                ? Color.accentColor
                                : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(DockPressStyle())
            .help(L10n.t(.changeFolderIcon))
            .accessibilityLabel(L10n.t(.changeFolderIcon))

            Spacer(minLength: compact ? 4 : 6)

            Button(L10n.t(.dissolveFolder)) {
                withAnimation(PanelMotion.libraryLayout) {
                    model.dissolveFolder(folderID)
                }
                onClose()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.red)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.red.opacity(0.08)))
            .fixedSize()
        }
    }

    private var nameField: some View {
        TextField(L10n.t(.folderNamePlaceholder), text: $state.nameDraft)
            .textFieldStyle(.plain)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.primary)
            .focused($nameFocused)
            .onSubmit { commitNameEdit() }
            .onExitCommand { cancelNameEdit() }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5)
            )
            .frame(minWidth: 60, idealWidth: 170, maxWidth: 240)
            .onChange(of: nameFocused) { _, focused in
                if !focused && state.isEditingName {
                    commitNameEdit()
                }
            }
    }

    // MARK: Apps

    private func appGrid(appIDs: [String]) -> some View {
        ScrollView {
            LazyVGrid(columns: launchpadGridColumns(metrics), alignment: .center, spacing: metrics.rowSpacing) {
                ForEach(appIDs, id: \.self) { appID in
                    AppTileView(
                        model: model,
                        appID: appID,
                        iconSize: metrics.iconSize,
                        showLabel: true,
                        showRunningIndicator: true,
                        showBadge: showBadges,
                        onTap: {
                            let model = self.model
                            let dismiss = onDismiss
                            DispatchQueue.main.asyncAfter(deadline: .now() + PanelMotion.launchTapDelay) {
                                model.launchApp(appID)
                                dismiss()
                            }
                        },
                        bounceEdge: edge
                    )
                    .frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .top)
                    .onDrag {
                        dragCoordinator.begin(payload: DragPayload.app(appID, sourceFolder: folderID))
                        return LaunchDockDragPayload.provider(for: DragPayload.app(appID, sourceFolder: folderID))
                    }
                    .contextMenu {
                        launchpadAppContextMenu(
                            model: model,
                            appID: appID,
                            onOpen: {
                                model.launchApp(appID)
                                onDismiss()
                            }
                        )
                    }
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.82).combined(with: .opacity),
                            removal: .scale(scale: 0.72).combined(with: .opacity)
                        )
                    )
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .animation(PanelMotion.libraryLayout, value: appIDs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dragOutHint: some View {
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
        .onDrop(of: [LaunchDockDragPayload.contentType], isTargeted: $state.dropTargeted) { providers in
            LaunchDockDragPayload.load(from: providers) { payload in
                dragCoordinator.end()
                if let parsed = DragPayload.parseApp(payload) {
                    withAnimation(PanelMotion.libraryLayout) {
                        model.moveAppOutOfFolder(appID: parsed.appID, folderID: folderID)
                    }
                }
            }
            return true
        }
        .animation(PanelMotion.dropHighlight, value: state.dropTargeted)
    }

    // MARK: Rename & icon actions

    private func beginNameEdit() {
        guard model.config.library.folders[folderID] != nil else { return }
        if state.showIconPicker {
            withAnimation(PanelMotion.quickSwap) { state.showIconPicker = false }
        }
        state.nameDraft = model.config.library.folders[folderID]?.name ?? ""
        state.isEditingName = true
        DispatchQueue.main.async {
            nameFocused = true
        }
    }

    private func cancelNameEdit() {
        state.isEditingName = false
        nameFocused = false
    }

    private func commitNameEdit() {
        guard state.isEditingName else { return }
        state.isEditingName = false
        nameFocused = false
        let trimmed = state.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name never replaces the stored one: the field closes and the old name returns.
        guard !trimmed.isEmpty else { return }
        if trimmed != model.config.library.folders[folderID]?.name {
            model.renameFolder(folderID, to: trimmed)
        }
    }

    private func toggleIconPicker() {
        if state.isEditingName {
            commitNameEdit()
        }
        if state.showIconPicker {
            closeIconPicker()
            return
        }
        withAnimation(PanelMotion.quickSwap) {
            if let icon = model.config.library.folders[folderID]?.icon.flatMap({ FolderIconAvailability.resolve($0) }) {
                switch icon.kind {
                case .symbol:
                    state.colorID = icon.color
                    state.iconTab = .symbol
                case .emoji:
                    state.iconTab = .emoji
                }
            } else {
                state.iconTab = .symbol
            }
            state.showIconPicker = true
        }
    }

    private func closeIconPicker() {
        withAnimation(PanelMotion.quickSwap) {
            state.showIconPicker = false
        }
    }

    /// Lets Escape close the inline rename field or the icon picker before `DockInstance`
    /// would otherwise treat Escape as "dismiss the whole Launchpad panel".
    private func syncEscapeInterceptor() {
        guard state.isEditingName || state.showIconPicker else {
            model.panelEscapeInterceptor = nil
            return
        }
        let stateRef = state
        model.panelEscapeInterceptor = { [weak stateRef] in
            guard let stateRef else { return false }
            if stateRef.isEditingName {
                stateRef.isEditingName = false
                return true
            }
            if stateRef.showIconPicker {
                withAnimation(PanelMotion.quickSwap) {
                    stateRef.showIconPicker = false
                }
                return true
            }
            return false
        }
    }
}
