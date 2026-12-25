import Foundation

public enum DockPhase: String, Equatable, Sendable {
    case desktopPinned
    case desktopHidden
    case fullscreenHidden
    case revealed
    case expanded

    /// Strip is hidden and only the edge trigger is visible.
    public var isHidden: Bool {
        self == .desktopHidden || self == .fullscreenHidden
    }
}

public enum DockEvent: Equatable, Sendable {
    case fullscreenChanged(Bool)
    case edgeEntered
    case edgeExited
    case stripEntered
    case stripExited
    case stripClicked
    case revealTimeout
    case hideTimeout(pointerInside: Bool)
    case dismiss
    case hotkeyPressed
    case otherDockExpanded
    /// The active Space changed and full-screen state was refreshed. Resting phases stay put
    /// (the coordinator re-asserts visible panels on the new Space); transient surfaces collapse.
    case spaceSwitched
}

public enum DockEffect: Equatable, Sendable {
    case scheduleReveal(Double)
    case cancelReveal
    case scheduleHide(Double)
    case cancelHide
    case showTrigger
    case hideTrigger
    case showStrip
    case hideStrip
    case showPanel(focusSearch: Bool)
    case hidePanel
}

/// Pure state machine for one LaunchDock instance. Timing lives in the caller:
/// the machine emits effects such as `.scheduleReveal(0.08)` and expects a
/// `.revealTimeout` event when the timer fires.
public struct DockStateMachine: Equatable, Sendable {
    public private(set) var phase: DockPhase
    public private(set) var autoHide: Bool
    private var fullscreen: Bool
    private var revealPending: Bool = false

    /// Whether this dock currently follows full-screen Space semantics (edge-triggered quick
    /// reveal instead of the desktop resting phase).
    public var isFullscreen: Bool { fullscreen }

    public init(startsFullscreen: Bool, autoHide: Bool = false) {
        self.fullscreen = startsFullscreen
        self.autoHide = autoHide
        self.phase = startsFullscreen ? .fullscreenHidden : (autoHide ? .desktopHidden : .desktopPinned)
    }

    /// Switches auto-hide at runtime (from Settings) and moves to the matching resting phase.
    public mutating func setAutoHide(_ enabled: Bool) -> [DockEffect] {
        guard autoHide != enabled else { return [] }
        autoHide = enabled
        guard !fullscreen else { return [] }
        switch phase {
        case .desktopPinned:
            guard enabled else { return [] }
            revealPending = false
            phase = .desktopHidden
            return [.cancelReveal, .cancelHide, .hideStrip, .showTrigger]
        case .desktopHidden, .revealed:
            guard !enabled else { return [] }
            revealPending = false
            phase = .desktopPinned
            return [.cancelReveal, .cancelHide, .hideTrigger, .showStrip]
        case .fullscreenHidden, .expanded:
            return []
        }
    }

    public mutating func handle(
        _ event: DockEvent,
        revealDelay: Double = 0.08,
        hideDelay: Double = 0.45
    ) -> [DockEffect] {
        switch event {
        case .fullscreenChanged(let isFullscreen):
            return handleFullscreen(isFullscreen)

        case .edgeEntered:
            guard phase.isHidden else { return [] }
            revealPending = true
            return [.scheduleReveal(revealDelay)]

        case .edgeExited:
            switch phase {
            case .desktopHidden, .fullscreenHidden:
                revealPending = false
                return [.cancelReveal]
            case .revealed:
                return [.scheduleHide(hideDelay)]
            case .desktopPinned, .expanded:
                return []
            }

        case .revealTimeout:
            guard phase.isHidden, revealPending else { return [] }
            revealPending = false
            phase = .revealed
            return [.cancelReveal, .showStrip]

        case .stripEntered:
            guard phase == .revealed else { return [] }
            return [.cancelHide]

        case .stripExited:
            guard phase == .revealed else { return [] }
            return [.scheduleHide(hideDelay)]

        case .hideTimeout(let pointerInside):
            guard phase == .revealed else { return [] }
            if pointerInside {
                return [.cancelHide]
            }
            phase = restingPhase
            return [.cancelHide, .hideStrip]

        case .stripClicked:
            switch phase {
            case .desktopPinned:
                phase = .expanded
                return [.hideStrip, .showPanel(focusSearch: true)]
            case .revealed:
                phase = .expanded
                return [.cancelHide, .hideStrip, .showPanel(focusSearch: true)]
            case .desktopHidden, .fullscreenHidden, .expanded:
                return []
            }

        case .hotkeyPressed:
            switch phase {
            case .desktopPinned:
                phase = .expanded
                return [.hideStrip, .showPanel(focusSearch: true)]
            case .desktopHidden, .fullscreenHidden:
                revealPending = false
                phase = .expanded
                return [.cancelReveal, .showPanel(focusSearch: true)]
            case .revealed:
                phase = .expanded
                return [.cancelHide, .hideStrip, .showPanel(focusSearch: true)]
            case .expanded:
                return dismissEffects()
            }

        case .dismiss:
            guard phase == .expanded else { return [] }
            return dismissEffects()

        case .otherDockExpanded:
            switch phase {
            case .expanded:
                return dismissEffects()
            case .revealed:
                revealPending = false
                phase = restingPhase
                return [.cancelHide, .hideStrip]
            case .desktopPinned, .desktopHidden, .fullscreenHidden:
                return []
            }

        case .spaceSwitched:
            switch phase {
            case .expanded:
                return dismissEffects()
            case .revealed:
                revealPending = false
                phase = restingPhase
                return [.cancelHide, .hideStrip]
            case .desktopPinned, .desktopHidden, .fullscreenHidden:
                return []
            }
        }
    }

    /// Phase to settle into when the strip/panel is dismissed or hidden.
    private var restingPhase: DockPhase {
        if fullscreen { return .fullscreenHidden }
        return autoHide ? .desktopHidden : .desktopPinned
    }

    private mutating func handleFullscreen(_ isFullscreen: Bool) -> [DockEffect] {
        if isFullscreen == fullscreen {
            return []
        }
        fullscreen = isFullscreen
        if isFullscreen {
            guard phase != .fullscreenHidden else { return [] }
            revealPending = false
            phase = .fullscreenHidden
            return [.cancelReveal, .cancelHide, .hidePanel, .hideStrip, .showTrigger]
        } else {
            guard phase != .desktopPinned else { return [] }
            let wasExpanded = phase == .expanded
            revealPending = false
            var effects: [DockEffect] = [.cancelReveal, .cancelHide, .hideTrigger, .hideStrip]
            if wasExpanded { effects.append(.hidePanel) }
            if autoHide {
                phase = .desktopHidden
                effects.append(.showTrigger)
            } else {
                phase = .desktopPinned
                effects.append(.showStrip)
            }
            return effects
        }
    }

    private mutating func dismissEffects() -> [DockEffect] {
        revealPending = false
        phase = restingPhase
        var effects: [DockEffect] = [.cancelReveal, .cancelHide, .hidePanel]
        if phase.isHidden {
            effects.append(.hideStrip)
            effects.append(.showTrigger)
        } else {
            effects.append(.showStrip)
        }
        return effects
    }
}
