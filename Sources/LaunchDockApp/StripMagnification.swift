import SwiftUI
import AppKit
import QuartzCore
import LaunchDockCore

extension Edge {
    /// Anchor for tile magnification: tiles grow away from their physical screen edge.
    var magnificationScaleAnchor: UnitPoint {
        switch self {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }
}

/// Origin of a strip's padded content wrapper in the interactive strip's coordinate space.
/// Scroll offsets move this origin; the magnification layout uses it to convert the pointer
/// from panel coordinates into content coordinates and to align the overlay's duplicate row.
struct StripContentOriginKey: PreferenceKey {
    static var defaultValue: CGPoint = .zero
    static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
        value = nextValue()
    }
}

/// Per-dock magnification layout published only to the interactive strip's lightweight hit
/// targets. Pointer moves never invalidate the strip's tile content: each cell wrapper just
/// applies its own scale/offset so clicks, right-clicks and drags keep following the enlarged
/// tiles drawn by the AppKit overlay.
final class StripMagnifyHitModel: ObservableObject {
    @Published private(set) var layout: DockMagnifyLayout?

    func set(_ newLayout: DockMagnifyLayout?) {
        guard layout != newLayout else { return }
        layout = newLayout
    }
}

/// Wraps one interactive strip cell and applies the current magnification transform for its
/// index. Observing `hits` here (instead of in `DockStripLiveContent`) keeps pointer updates
/// scoped to this thin transform wrapper rather than re-evaluating the whole strip body.
struct StripMagnifyHitTarget<Content: View>: View {
    @ObservedObject var hits: StripMagnifyHitModel
    let index: Int
    let edge: Edge
    let content: Content

    var body: some View {
        let scale = hits.layout?.scale(at: index) ?? 1
        let offset = hits.layout?.offset(at: index) ?? 0
        content
            .scaleEffect(scale, anchor: edge.magnificationScaleAnchor)
            .offset(
                x: edge.isVertical ? 0 : offset,
                y: edge.isVertical ? offset : 0
            )
    }
}

/// Per-dock pointer magnification state, shared by the interactive strip (which reports the
/// pointer, runs hit-target transforms and all hit testing) and the click-through AppKit
/// overlay (whose hosted cells are moved with direct Core Animation layer transforms).
final class StripMagnificationModel: ObservableObject {
    static let enterDuration: TimeInterval = 0.10
    static let leaveDuration: TimeInterval = 0.15
    /// Wait for the overlay window (whose hosted cells are already laid out at identity) to come
    /// on screen before hiding the base artwork and starting the growth curve in the same tick.
    static let entryCommitDelay: TimeInterval = 0.025
    /// After the leave animation settles at identity, wait one display turn while the base
    /// artwork is restored underneath the identical overlay before ordering the overlay out.
    static let exitHandoffDelay: TimeInterval = 0.035

    /// Layout published to the interactive strip's hit targets. Kept separate from this model
    /// so pointer updates never invalidate the strip body (which only observes `baseHidden`).
    let hits = StripMagnifyHitModel()

    /// True from pointer entry until the leave animation and handoff finish: the overlay
    /// window should be on screen. Not `@Published`: the strip body does not depend on it.
    private(set) var isActive = false
    /// True only while the overlay is actually drawing the tiles and the base strip must hide
    /// its artwork. Kept separate from `isActive` so the base artwork stays visible until the
    /// overlay window has had a display turn to appear (hiding it immediately causes a
    /// one-frame blank when no icons are drawn by either layer).
    @Published private(set) var baseHidden = false

    /// Padded content wrapper origin in panel coordinates.
    private(set) var contentOrigin: CGPoint = .zero

    /// Called when the overlay should be ordered in (`true`) or can be ordered out (`false`).
    var onActiveChange: ((Bool) -> Void)?
    /// Called on every pointer change with the overlay layout (`nil` = identity/rest), the
    /// current content origin, and whether the change should ease (entry/leave) or track the
    /// pointer directly.
    var onOverlayLayout: ((DockMagnifyLayout?, CGPoint, Bool, TimeInterval) -> Void)?

    private var layoutCells: [DockMagnifyCell] = []
    private var layoutSpacing: CGFloat = 0
    private var layoutIconSize: CGFloat = 48
    private var layoutStrength: Double = 0

    /// Pointer position in strip content coordinates, or nil while settled/at rest.
    private var pointerAlong: CGFloat?
    private var rootPointerAlong: CGFloat?
    private var originAlong: CGFloat = 0
    private var entryPending = false
    private var activateWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var finalizeWork: DispatchWorkItem?

    /// Updates the geometry inputs used to compute per-cell layouts. Called whenever the dock's
    /// cells, spacing, icon size or magnification strength changes.
    func configure(cells: [DockMagnifyCell], spacing: CGFloat, iconSize: CGFloat, strength: Double) {
        layoutCells = cells
        layoutSpacing = spacing
        layoutIconSize = iconSize
        layoutStrength = strength
        guard isActive, !entryPending, pointerAlong != nil else { return }
        publishLayout(makeLayout(), animated: false, duration: 0)
    }

    private func makeLayout() -> DockMagnifyLayout? {
        guard let pointerAlong else { return nil }
        return DockMagnification.layout(
            cells: layoutCells,
            spacing: layoutSpacing,
            iconSize: layoutIconSize,
            strength: layoutStrength,
            pointer: pointerAlong
        )
    }

    private func publishLayout(_ layout: DockMagnifyLayout?, animated: Bool, duration: TimeInterval) {
        hits.set(layout)
        onOverlayLayout?(layout, contentOrigin, animated, duration)
    }

    func hover(rootAlong: CGFloat, originAlong: CGFloat, reduceMotion: Bool) {
        settleWork?.cancel()
        settleWork = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        self.originAlong = originAlong
        rootPointerAlong = rootAlong
        if !isActive {
            // Order the overlay window in (its hosted cells are already laid out at identity
            // because it stays mounted) while the base artwork keeps drawing. After one display
            // turn the overlay is on screen; then start the growth curve and hide the base
            // artwork in the same tick, so neither layer is ever missing a frame.
            isActive = true
            entryPending = true
            onActiveChange?(true)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isActive, self.entryPending, let root = self.rootPointerAlong else { return }
                self.entryPending = false
                self.activateWork = nil
                self.pointerAlong = root - self.originAlong
                self.publishLayout(
                    self.makeLayout(),
                    animated: !reduceMotion,
                    duration: reduceMotion ? 0 : Self.enterDuration
                )
                if !self.baseHidden { self.baseHidden = true }
            }
            activateWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.entryCommitDelay, execute: work)
            return
        }
        guard !entryPending else { return }
        if !baseHidden { baseHidden = true }
        let previous = pointerAlong
        pointerAlong = rootAlong - originAlong
        // Pointer came back during the leave animation or exit handoff: grow again from
        // identity (the overlay is already on screen).
        let animate = previous == nil && !reduceMotion
        publishLayout(makeLayout(), animated: animate, duration: animate ? Self.enterDuration : 0)
    }

    func leave(reduceMotion: Bool) {
        guard isActive else { return }
        rootPointerAlong = nil
        activateWork?.cancel()
        activateWork = nil
        settleWork?.cancel()
        settleWork = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        if entryPending {
            // The overlay was just ordered in and the base artwork was never hidden.
            entryPending = false
            if pointerAlong != nil { pointerAlong = nil }
            publishLayout(nil, animated: false, duration: 0)
            finish()
            return
        }
        let duration = reduceMotion ? 0.08 : Self.leaveDuration
        let wasTracking = pointerAlong != nil
        pointerAlong = nil
        if wasTracking {
            publishLayout(nil, animated: !reduceMotion, duration: reduceMotion ? 0 : duration)
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.pointerAlong == nil, !self.entryPending else { return }
            self.settleWork = nil
            // Overlay now draws the identity row on top of the strip: restore the base artwork
            // underneath it first, then order the overlay out one display turn later.
            if self.baseHidden { self.baseHidden = false }
            let finalize = DispatchWorkItem { [weak self] in
                guard let self, self.isActive, self.pointerAlong == nil, !self.entryPending, !self.baseHidden else { return }
                self.finalizeWork = nil
                self.finish()
            }
            self.finalizeWork = finalize
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.exitHandoffDelay, execute: finalize)
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.02, execute: work)
    }

    private func finish() {
        let wasActive = isActive
        isActive = false
        if baseHidden { baseHidden = false }
        if wasActive { onActiveChange?(false) }
    }

    func setContentOrigin(_ origin: CGPoint, vertical: Bool) {
        contentOrigin = origin
        let along = vertical ? origin.y : origin.x
        guard along != originAlong else { return }
        originAlong = along
        if isActive, !entryPending, let root = rootPointerAlong, pointerAlong != nil {
            pointerAlong = root - along
            publishLayout(makeLayout(), animated: false, duration: 0)
        }
    }

    /// Clears magnification immediately (strip hidden, drag started, configuration changed).
    func reset() {
        activateWork?.cancel()
        activateWork = nil
        settleWork?.cancel()
        settleWork = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        entryPending = false
        rootPointerAlong = nil
        pointerAlong = nil
        publishLayout(nil, animated: false, duration: 0)
        if baseHidden { baseHidden = false }
        if isActive { finish() }
    }
}

// MARK: - AppKit magnification overlay

private enum OverlayCellKind {
    case pinned(PinnedItem)
    case transient(RunningAppSnapshot)
    case divider
    case mirrored(MinimizedWindowEntry)
}

/// Hosted overlay roots observe the model so badge / language / title changes repaint the
/// cell content in place without touching the container layer transform set by pointer tracking.
/// Each tile is passed a small state fingerprint derived from the model values it renders as
/// `stateKey`: the inner tile views receive only stable references and non-capturing closures,
/// so SwiftUI would otherwise consider their inputs unchanged and skip re-evaluating their
/// bodies when a badge or running-indicator value changes. A changed stored property forces the
/// inner body to re-evaluate (and only then) without changing view identity, so launch-bounce
/// and press-feedback state survives while the overlay's badges stay in lockstep with the strip.
private struct OverlayPinnedCellRoot: View {
    @ObservedObject var model: AppModel
    let item: PinnedItem
    let dock: DockConfig
    let tapFeedback: StripTapFeedbackModel
    let feedbackKey: String

    private var stateKey: String {
        switch item {
        case .app(let appID):
            let app = model.config.library.apps[appID]
            return DockMagnifyOverlayIdentity.pinnedStateKey(
                for: item,
                app: app,
                folder: nil,
                isRunning: model.runningBundleIDs.contains(appID),
                badge: app.flatMap { model.badge(for: $0) },
                language: L10n.language
            )
        case .folder(let folderID):
            return DockMagnifyOverlayIdentity.pinnedStateKey(
                for: item,
                app: nil,
                folder: model.config.library.folders[folderID],
                isRunning: false,
                badge: nil,
                language: L10n.language
            )
        case .launcher, .trash, .separator:
            return DockMagnifyOverlayIdentity.pinnedStateKey(
                for: item,
                app: nil,
                folder: nil,
                isRunning: false,
                badge: nil,
                language: L10n.language
            )
        }
    }

    var body: some View {
        StripPinnedItemContentView(
            model: model,
            item: item,
            dock: dock,
            onLauncher: {},
            onAppTap: { _ in },
            onFolderTap: { _ in },
            onOpenTrash: {},
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey,
            stateKey: stateKey
        )
        .accessibilityHidden(true)
    }
}

private struct OverlayTransientCellRoot: View {
    @ObservedObject var model: AppModel
    let app: RunningAppSnapshot
    let dock: DockConfig
    let tapFeedback: StripTapFeedbackModel
    let feedbackKey: String

    private var stateKey: String {
        let libraryApp = model.config.library.apps[app.bundleID]
        return DockMagnifyOverlayIdentity.transientStateKey(
            appID: app.bundleID,
            name: model.displayName(forRunning: app),
            libraryApp: libraryApp,
            badge: libraryApp.flatMap { model.badge(for: $0) },
            language: L10n.language
        )
    }

    var body: some View {
        StripTransientAppContentView(
            model: model,
            app: app,
            dock: dock,
            onTap: {},
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey,
            stateKey: stateKey
        )
        .accessibilityHidden(true)
    }
}

private struct OverlayMinimizedCellRoot: View {
    @ObservedObject var model: AppModel
    let entry: MinimizedWindowEntry
    let iconSize: CGFloat
    let showLabel: Bool
    let tapFeedback: StripTapFeedbackModel
    let feedbackKey: String

    private var stateKey: String {
        DockMagnifyOverlayIdentity.minimizedStateKey(entry, language: L10n.language)
    }

    var body: some View {
        MinimizedWindowTileView(
            model: model,
            entry: entry,
            iconSize: iconSize,
            showLabel: showLabel,
            onTap: {},
            tapFeedback: tapFeedback,
            feedbackKey: feedbackKey,
            stateKey: stateKey
        )
        .accessibilityHidden(true)
    }
}

/// One hosted tile in the magnification overlay. Its container layer is transformed directly
/// on each pointer move (scale around the center plus the offset that anchors growth to the
/// screen edge), so SwiftUI only paints the tile once and never re-renders while tracking.
final class MagnifyOverlayCellView: NSView {
    let index: Int
    let scales: Bool
    let cellSize: CGSize
    var baseCenter: CGPoint = .zero

    init(index: Int, scales: Bool, cellSize: CGSize, hostingView: NSView) {
        self.index = index
        self.scales = scales
        self.cellSize = cellSize
        super.init(frame: NSRect(origin: .zero, size: cellSize))
        wantsLayer = true
        // AppKit keeps backing layers anchored at (0, 0) with position = frame origin; the
        // target geometry below is computed in that convention (setting anchorPoint here would
        // be reset the next time AppKit assigns the view's frame).
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Target layer transform and position for the current magnification layout, in AppKit's
    /// unflipped (y-up) coordinates with the layer anchored at its bottom-left origin. Scaling
    /// mirrors SwiftUI's edge anchors: the tile stays flush with the screen-edge side and grows
    /// away from it, horizontally centered on bottom/top edges and vertically centered on
    /// left/right edges. Layout offsets run along the strip axis (top-left, axis-forward), so
    /// vertical-axis offsets are negated in AppKit coordinates.
    func targetGeometry(
        layout: DockMagnifyLayout?,
        edge: Edge
    ) -> (transform: CATransform3D, position: CGPoint) {
        let placement = DockMagnifyOverlayGeometry.layerPlacement(
            edge: edge,
            cellSize: cellSize,
            baseCenter: baseCenter,
            scale: layout?.scale(at: index) ?? 1,
            offset: layout?.offset(at: index) ?? 0,
            scales: scales
        )
        return (CATransform3DMakeScale(placement.scale, placement.scale, 1), placement.origin)
    }
}

/// Click-through overlay window content for a collapsed strip. Mirrors the strip's visual row
/// (same padded, centered layout computed from `DockStripCalculator` metrics) using one hosted
/// SwiftUI view per cell, and moves the cells with Core Animation layer transforms. Pointer
/// tracking therefore costs a layout computation plus a handful of layer property writes,
/// with no SwiftUI body evaluation, layout pass or icon re-render per frame.
final class MagnifyOverlayView: NSView {
    private static let transformAnimationKey = "launchdock.magnify.transform"
    private static let positionAnimationKey = "launchdock.magnify.position"

    private struct CellSpec: Equatable {
        var along: CGFloat
        var cross: CGFloat
        var scales: Bool
    }

    private struct ContentSignature: Equatable {
        var edge: Edge
        var dock: DockConfig
        var transient: [RunningAppSnapshot]
        var mirrored: [MinimizedWindowEntry]
        var language: AppLanguage
    }

    private let model: AppModel
    private let displayUUID: String
    private let dockID: UUID
    private let tapFeedback: StripTapFeedbackModel

    private var edge: Edge = .left
    private var pillSize: CGSize = .zero
    private var headroom: CGFloat = 0
    private var spacing: CGFloat = 0
    private var specs: [CellSpec] = []
    private var cells: [MagnifyOverlayCellView] = []
    private var contentSignature: ContentSignature?
    private var contentOrigin: CGPoint = .zero
    private var currentLayout: DockMagnifyLayout?

    init(model: AppModel, displayUUID: String, dockID: UUID, tapFeedback: StripTapFeedbackModel) {
        self.model = model
        self.displayUUID = displayUUID
        self.dockID = dockID
        self.tapFeedback = tapFeedback
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutCells()
    }

    override func layout() {
        super.layout()
        layoutCells()
    }

    /// Reconciles the overlay with the dock's current cells. Returns `true` when the hosted
    /// cell set was rebuilt (so the caller can reset an in-flight magnification).
    @discardableResult
    func rebuild(
        edge: Edge,
        pillSize: CGSize,
        headroom: CGFloat,
        spacing: CGFloat,
        dock: DockConfig,
        transient: [RunningAppSnapshot],
        mirrored: [MinimizedWindowEntry]
    ) -> Bool {
        self.edge = edge
        self.pillSize = pillSize
        self.headroom = max(0, headroom)
        self.spacing = max(0, spacing)
        let signature = ContentSignature(
            edge: edge,
            dock: dock,
            transient: transient,
            mirrored: mirrored,
            language: L10n.language
        )
        if signature != contentSignature || cells.isEmpty {
            contentSignature = signature
            rebuildCells(edge: edge, dock: dock, transient: transient, mirrored: mirrored)
            layoutCells()
            return true
        }
        layoutCells()
        return false
    }

    /// Applies a magnification layout published by `StripMagnificationModel`. `layout == nil`
    /// returns every cell to its base frame.
    func apply(
        layout: DockMagnifyLayout?,
        contentOrigin: CGPoint,
        animated: Bool,
        duration: TimeInterval
    ) {
        let originChanged = self.contentOrigin != contentOrigin
        self.contentOrigin = contentOrigin
        currentLayout = layout
        if originChanged {
            layoutCells(applyTransform: false)
        }
        applyTransforms(layout: layout, animated: animated && duration > 0, duration: duration)
    }

    // MARK: Cell construction

    private func rebuildCells(
        edge: Edge,
        dock: DockConfig,
        transient: [RunningAppSnapshot],
        mirrored: [MinimizedWindowEntry]
    ) {
        for cell in cells {
            cell.removeFromSuperview()
        }
        cells.removeAll()
        specs.removeAll()

        var kinds: [OverlayCellKind] = dock.pinned.map { .pinned($0) }
        kinds.append(contentsOf: transient.map { .transient($0) })
        let hasMirrorDivider = !mirrored.isEmpty && (!dock.pinned.isEmpty || !transient.isEmpty)
        if hasMirrorDivider { kinds.append(.divider) }
        kinds.append(contentsOf: mirrored.map { .mirrored($0) })

        let magnifyCells = DockMagnification.cells(
            for: dock,
            mirroredWindowCount: mirrored.count,
            transientAppCount: transient.count
        )
        let count = min(kinds.count, magnifyCells.count)
        let vertical = edge.isVertical
        for index in 0..<count {
            let magnifyCell = magnifyCells[index]
            let cellSize = vertical
                ? CGSize(width: magnifyCell.cross, height: magnifyCell.along)
                : CGSize(width: magnifyCell.along, height: magnifyCell.cross)
            let root = rootView(for: kinds[index], index: index, dock: dock, edge: edge)
                .frame(width: cellSize.width, height: cellSize.height, alignment: .center)
            let hosting = NSHostingView(rootView: AnyView(root))
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            let cellView = MagnifyOverlayCellView(
                index: index,
                scales: magnifyCell.scales,
                cellSize: cellSize,
                hostingView: hosting
            )
            addSubview(cellView)
            cells.append(cellView)
            specs.append(CellSpec(along: magnifyCell.along, cross: magnifyCell.cross, scales: magnifyCell.scales))
        }
    }

    @ViewBuilder
    private func rootView(
        for kind: OverlayCellKind,
        index: Int,
        dock: DockConfig,
        edge: Edge
    ) -> some View {
        switch kind {
        case .pinned(let item):
            OverlayPinnedCellRoot(
                model: model,
                item: item,
                dock: dock,
                tapFeedback: tapFeedback,
                feedbackKey: "pin-\(index)"
            )
        case .transient(let app):
            OverlayTransientCellRoot(
                model: model,
                app: app,
                dock: dock,
                tapFeedback: tapFeedback,
                feedbackKey: "run-\(app.bundleID)"
            )
        case .divider:
            StripSeparatorVisual(vertical: edge.isVertical)
                .accessibilityHidden(true)
        case .mirrored(let entry):
            OverlayMinimizedCellRoot(
                model: model,
                entry: entry,
                iconSize: CGFloat(dock.appearance.iconSize),
                showLabel: dock.appearance.showLabels,
                tapFeedback: tapFeedback,
                feedbackKey: "window-\(entry.id)"
            )
        }
    }

    // MARK: Layout & transforms

    /// Positions every hosted cell at its base frame (identity magnification) in this view's
    /// unflipped AppKit coordinates, mirroring the interactive strip's centered padded row.
    private func layoutCells(applyTransform: Bool = true) {
        let stageSize = bounds.size
        guard stageSize.width > 0, stageSize.height > 0, !cells.isEmpty else { return }
        let magnifyCells = specs.map { DockMagnifyCell(along: $0.along, cross: $0.cross, scales: $0.scales) }
        let frames = DockMagnifyOverlayGeometry.baseFrames(
            edge: edge,
            pillSize: pillSize,
            headroom: headroom,
            spacing: spacing,
            cells: magnifyCells,
            contentOrigin: contentOrigin,
            stageSize: stageSize
        )
        guard frames.count == cells.count else { return }
        for (cell, placement) in zip(cells, frames) {
            cell.layer?.removeAllAnimations()
            cell.frame = placement.frame
            cell.baseCenter = placement.center
        }
        if applyTransform {
            applyTransforms(layout: currentLayout, animated: false, duration: 0)
        }
    }

    private func applyTransforms(layout: DockMagnifyLayout?, animated: Bool, duration: TimeInterval) {
        guard !cells.isEmpty else { return }
        if animated, duration > 0 {
            let timing = CAMediaTimingFunction(name: .easeOut)
            for cell in cells {
                guard let layer = cell.layer else { continue }
                let target = cell.targetGeometry(layout: layout, edge: edge)
                let presentation = layer.presentation()
                let fromTransform = presentation?.transform ?? layer.transform
                let fromPosition = presentation?.position ?? layer.position
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.transform = target.transform
                layer.position = target.position
                CATransaction.commit()

                let transformAnimation = CABasicAnimation(keyPath: "transform")
                transformAnimation.fromValue = NSValue(caTransform3D: fromTransform)
                transformAnimation.toValue = NSValue(caTransform3D: target.transform)
                let positionAnimation = CABasicAnimation(keyPath: "position")
                positionAnimation.fromValue = NSValue(point: fromPosition)
                positionAnimation.toValue = NSValue(point: target.position)
                for (animation, key) in [
                    (transformAnimation, Self.transformAnimationKey),
                    (positionAnimation, Self.positionAnimationKey)
                ] {
                    animation.duration = duration
                    animation.timingFunction = timing
                    layer.add(animation, forKey: key)
                }
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for cell in cells {
                guard let layer = cell.layer else { continue }
                layer.removeAnimation(forKey: Self.transformAnimationKey)
                layer.removeAnimation(forKey: Self.positionAnimationKey)
                let target = cell.targetGeometry(layout: layout, edge: edge)
                layer.transform = target.transform
                layer.position = target.position
            }
            CATransaction.commit()
        }
    }
}
