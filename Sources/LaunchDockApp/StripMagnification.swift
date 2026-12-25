import SwiftUI
import AppKit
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

/// Per-dock pointer magnification state, shared by the interactive strip (which reports the
/// pointer, runs the base layout and all hit testing) and the click-through overlay window
/// (which draws the oversized tiles above the pill).
final class StripMagnificationModel: ObservableObject {
    static let enterAnimation = Animation.easeOut(duration: 0.10)
    static let leaveAnimation = Animation.easeOut(duration: 0.15)
    static let leaveDuration: TimeInterval = 0.15
    /// Wait for the overlay window (whose content is pre-rendered at identity) to come on
    /// screen before hiding the base artwork and starting the growth curve in the same tick.
    static let entryCommitDelay: TimeInterval = 0.025
    /// After the leave animation settles at identity, wait one display turn while the base
    /// artwork is restored underneath the identical overlay before ordering the overlay out.
    static let exitHandoffDelay: TimeInterval = 0.035

    /// Pointer position in strip content coordinates, or nil while settled/at rest.
    @Published private(set) var pointerAlong: CGFloat?
    /// True from pointer entry until the leave animation and handoff finish: the overlay
    /// window should be on screen.
    @Published private(set) var isActive = false
    /// True only while the overlay is actually drawing the tiles and the base strip must hide
    /// its artwork. Kept separate from `isActive` so the base artwork stays visible until the
    /// overlay window has had a display turn to appear (hiding it immediately causes a
    /// one-frame blank when no icons are drawn by either layer).
    @Published private(set) var baseHidden = false
    /// Transaction animation used for the next `pointerAlong` change: entry/leave animate,
    /// continuous pointer tracking does not. Read by both views when `pointerAlong` publishes.
    private(set) var animation: Animation?
    /// Padded content wrapper origin in panel coordinates (non-published: only the pointer
    /// coordinate and the overlay's offset depend on it, and both refresh through `pointerAlong`).
    private(set) var contentOrigin: CGPoint = .zero

    /// Called when the overlay should be ordered in (`true`) or can be ordered out (`false`).
    var onActiveChange: ((Bool) -> Void)?

    private var rootPointerAlong: CGFloat?
    private var originAlong: CGFloat = 0
    private var entryPending = false
    private var activateWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var finalizeWork: DispatchWorkItem?

    func hover(rootAlong: CGFloat, originAlong: CGFloat, reduceMotion: Bool) {
        settleWork?.cancel()
        settleWork = nil
        finalizeWork?.cancel()
        finalizeWork = nil
        self.originAlong = originAlong
        rootPointerAlong = rootAlong
        if !isActive {
            // Order the overlay window in (its SwiftUI content is already laid out at identity
            // because it stays mounted) while the base artwork keeps drawing. After one display
            // turn the overlay is on screen; then start the growth curve and hide the base
            // artwork in the same tick, so neither layer is ever missing a frame.
            isActive = true
            entryPending = true
            animation = nil
            onActiveChange?(true)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isActive, self.entryPending, let root = self.rootPointerAlong else { return }
                self.entryPending = false
                self.activateWork = nil
                self.animation = reduceMotion ? nil : Self.enterAnimation
                self.pointerAlong = root - self.originAlong
                if !self.baseHidden { self.baseHidden = true }
            }
            activateWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.entryCommitDelay, execute: work)
            return
        }
        guard !entryPending else { return }
        if !baseHidden { baseHidden = true }
        if pointerAlong == nil {
            // Pointer came back during the leave animation or exit handoff: grow again from
            // identity (the overlay is already on screen).
            animation = reduceMotion ? nil : Self.enterAnimation
            pointerAlong = rootAlong - originAlong
        } else {
            animation = nil
            pointerAlong = rootAlong - originAlong
        }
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
            animation = nil
            if pointerAlong != nil { pointerAlong = nil }
            finish()
            return
        }
        let duration = reduceMotion ? 0.08 : Self.leaveDuration
        animation = reduceMotion ? nil : Self.leaveAnimation
        if pointerAlong != nil { pointerAlong = nil }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.pointerAlong == nil, !self.entryPending else { return }
            self.settleWork = nil
            self.animation = nil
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
        animation = nil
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
            animation = nil
            pointerAlong = root - along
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
        animation = nil
        if pointerAlong != nil { pointerAlong = nil }
        if baseHidden { baseHidden = false }
        if isActive { finish() }
    }
}

/// Click-through overlay window content. It duplicates the strip's visual row (no gestures, no
/// glass pill) at the same layout offsets as the interactive strip, but hosted in a stage window
/// grown away from the screen edge so magnified tiles can extend past the pill.
struct DockStripOverlayView: View {
    @ObservedObject var model: AppModel
    let displayUUID: String
    let dockID: UUID
    @ObservedObject var presentation: PanelPresentation
    @ObservedObject var magnify: StripMagnificationModel
    let tapFeedback: StripTapFeedbackModel

    private var dock: DockConfig? {
        model.config.displays[displayUUID]?.docks.first(where: { $0.id == dockID })
    }

    private var edge: Edge { dock?.edge ?? .left }

    var body: some View {
        GeometryReader { geometry in
            // Kept mounted even while the overlay window is ordered out: SwiftUI renders this
            // identity layout ahead of time so the first visible frame after `orderFront` is
            // already complete (no blank frame while magnifying tiles are still being laid out).
            if let dock {
                let entries = pinnedStripEntries(dock.pinned)
                let transient = model.transientRunningApps(for: dock)
                let mirrored = dock.behavior.showMinimizedWindows ? model.minimizedWindows : []
                let showMirrorDivider = (!entries.isEmpty || !transient.isEmpty) && !mirrored.isEmpty
                let layout = DockMagnification.layout(
                    for: dock,
                    mirroredWindowCount: mirrored.count,
                    transientAppCount: transient.count,
                    pointer: magnify.pointerAlong
                )
                let metrics = DockStripCalculator.metrics(
                    for: dock,
                    mirroredWindowCount: mirrored.count,
                    transientAppCount: transient.count
                )
                let headroom = DockMagnification.stageHeadroom(
                    stripThickness: metrics.thickness,
                    cells: DockMagnification.cells(
                        for: dock,
                        mirroredWindowCount: mirrored.count,
                        transientAppCount: transient.count
                    ),
                    strength: dock.appearance.magnification
                )
                let pillSize = Self.pillSize(edge: dock.edge, thickness: metrics.thickness, stageSize: geometry.size)
                let pillOrigin = Self.pillOrigin(edge: dock.edge, headroom: headroom)
                ZStack(alignment: .topLeading) {
                    overlayRow(
                        dock: dock,
                        entries: entries,
                        transient: transient,
                        mirrored: mirrored,
                        showMirrorDivider: showMirrorDivider,
                        layout: layout,
                        pillSize: pillSize
                    )
                    .offset(
                        x: pillOrigin.x + magnify.contentOrigin.x,
                        y: pillOrigin.y + magnify.contentOrigin.y
                    )
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panelPresence(
            presentation,
            edge: edge,
            slideDistance: 28,
            hiddenScale: 0.96,
            show: PanelMotion.stripShow,
            hide: PanelMotion.stripHide
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Base pill size inside the stage window. The stage only grows across the dock's cross axis.
    private static func pillSize(edge: Edge, thickness: CGFloat, stageSize: CGSize) -> CGSize {
        if edge.isVertical {
            return CGSize(width: thickness, height: stageSize.height)
        }
        return CGSize(width: stageSize.width, height: thickness)
    }

    /// Top-left corner of the base pill in the stage window's SwiftUI coordinates.
    private static func pillOrigin(edge: Edge, headroom: CGFloat) -> CGPoint {
        switch edge {
        case .bottom: return CGPoint(x: 0, y: headroom)
        case .top, .left: return .zero
        case .right: return CGPoint(x: headroom, y: 0)
        }
    }

    @ViewBuilder
    private func overlayRow(
        dock: DockConfig,
        entries: [PinnedStripEntry],
        transient: [RunningAppSnapshot],
        mirrored: [MinimizedWindowEntry],
        showMirrorDivider: Bool,
        layout: DockMagnifyLayout,
        pillSize: CGSize
    ) -> some View {
        let spacing = CGFloat(dock.appearance.spacing)
        let transientBaseIndex = entries.count
        let dividerIndex = transientBaseIndex + transient.count
        let mirrorBaseIndex = dividerIndex + (showMirrorDivider ? 1 : 0)
        if dock.edge.isVertical {
            VStack(spacing: spacing) {
                ForEach(entries) { entry in
                    overlayPinnedCell(entry.item, index: entry.index, dock: dock, layout: layout)
                }
                ForEach(Array(transient.enumerated()), id: \.element.bundleID) { item in
                    overlayTransientCell(item.element, index: transientBaseIndex + item.offset, dock: dock, layout: layout)
                }
                if showMirrorDivider {
                    overlayTransform(
                        StripSeparatorVisual(vertical: true),
                        index: dividerIndex,
                        layout: layout,
                        dock: dock
                    )
                }
                ForEach(Array(mirrored.enumerated()), id: \.element.id) { item in
                    overlayTransform(
                        MinimizedWindowTileView(
                            model: model,
                            entry: item.element,
                            iconSize: CGFloat(dock.appearance.iconSize),
                            showLabel: dock.appearance.showLabels,
                            onTap: {},
                            tapFeedback: tapFeedback,
                            feedbackKey: "window-\(item.element.id)"
                        ),
                        index: mirrorBaseIndex + item.offset,
                        layout: layout,
                        dock: dock
                    )
                }
            }
            .padding(DockStripCalculator.padding)
            .frame(minWidth: pillSize.width, minHeight: pillSize.height, alignment: .center)
            .animation(magnify.animation, value: magnify.pointerAlong)
        } else {
            HStack(spacing: spacing) {
                ForEach(entries) { entry in
                    overlayPinnedCell(entry.item, index: entry.index, dock: dock, layout: layout)
                }
                ForEach(Array(transient.enumerated()), id: \.element.bundleID) { item in
                    overlayTransientCell(item.element, index: transientBaseIndex + item.offset, dock: dock, layout: layout)
                }
                if showMirrorDivider {
                    overlayTransform(
                        StripSeparatorVisual(vertical: false),
                        index: dividerIndex,
                        layout: layout,
                        dock: dock
                    )
                }
                ForEach(Array(mirrored.enumerated()), id: \.element.id) { item in
                    overlayTransform(
                        MinimizedWindowTileView(
                            model: model,
                            entry: item.element,
                            iconSize: CGFloat(dock.appearance.iconSize),
                            showLabel: dock.appearance.showLabels,
                            onTap: {},
                            tapFeedback: tapFeedback,
                            feedbackKey: "window-\(item.element.id)"
                        ),
                        index: mirrorBaseIndex + item.offset,
                        layout: layout,
                        dock: dock
                    )
                }
            }
            .padding(DockStripCalculator.padding)
            .frame(minWidth: pillSize.width, minHeight: pillSize.height, alignment: .center)
            .animation(magnify.animation, value: magnify.pointerAlong)
        }
    }

    private func overlayPinnedCell(
        _ item: PinnedItem,
        index: Int,
        dock: DockConfig,
        layout: DockMagnifyLayout
    ) -> some View {
        overlayTransform(
            StripPinnedItemContentView(
                model: model,
                item: item,
                dock: dock,
                onLauncher: {},
                onAppTap: { _ in },
                onFolderTap: { _ in },
                onOpenTrash: {},
                tapFeedback: tapFeedback,
                feedbackKey: "pin-\(index)"
            ),
            index: index,
            layout: layout,
            dock: dock
        )
    }

    private func overlayTransientCell(
        _ app: RunningAppSnapshot,
        index: Int,
        dock: DockConfig,
        layout: DockMagnifyLayout
    ) -> some View {
        overlayTransform(
            StripTransientAppContentView(
                model: model,
                app: app,
                dock: dock,
                onTap: {},
                tapFeedback: tapFeedback,
                feedbackKey: "run-\(app.bundleID)"
            ),
            index: index,
            layout: layout,
            dock: dock
        )
    }

    private func overlayTransform<Content: View>(
        _ view: Content,
        index: Int,
        layout: DockMagnifyLayout,
        dock: DockConfig
    ) -> some View {
        let scale = layout.scale(at: index)
        let offset = layout.offset(at: index)
        return view
            .scaleEffect(scale, anchor: dock.edge.magnificationScaleAnchor)
            .offset(
                x: dock.edge.isVertical ? 0 : offset,
                y: dock.edge.isVertical ? offset : 0
            )
    }
}
