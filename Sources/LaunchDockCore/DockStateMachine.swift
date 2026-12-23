import Foundation

public enum DockPhase: String, Equatable, Sendable {
    case desktopPinned
    case fullscreenHidden
    case revealed
    case expanded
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
    private var fullscreen: Bool
    private var revealPending: Bool = false

    public init(startsFullscreen: Bool) {
        self.fullscreen = startsFullscreen
        self.phase = startsFullscreen ? .fullscreenHidden : .desktopPinned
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
            guard phase == .fullscreenHidden else { return [] }
            revealPending = true
            return [.scheduleReveal(revealDelay)]

        case .edgeExited:
            switch phase {
            case .fullscreenHidden:
                revealPending = false
                return [.cancelReveal]
            case .revealed:
                return [.scheduleHide(hideDelay)]
            case .desktopPinned, .expanded:
                return []
            }

        case .revealTimeout:
            guard phase == .fullscreenHidden, revealPending else { return [] }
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
            phase = .fullscreenHidden
            return [.cancelHide, .hideStrip]

        case .stripClicked:
            switch phase {
            case .desktopPinned:
                phase = .expanded
                return [.hideStrip, .showPanel(focusSearch: true)]
            case .revealed:
                phase = .expanded
                return [.cancelHide, .hideStrip, .showPanel(focusSearch: true)]
            case .fullscreenHidden, .expanded:
                return []
            }

        case .hotkeyPressed:
            switch phase {
            case .desktopPinned:
                phase = .expanded
                return [.hideStrip, .showPanel(focusSearch: true)]
            case .fullscreenHidden:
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
                phase = .fullscreenHidden
                return [.cancelHide, .hideStrip]
            case .desktopPinned, .fullscreenHidden:
                return []
            }
        }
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
            phase = .desktopPinned
            var effects: [DockEffect] = [.cancelReveal, .cancelHide, .hideTrigger, .hideStrip]
            if wasExpanded { effects.append(.hidePanel) }
            effects.append(.showStrip)
            return effects
        }
    }

    private mutating func dismissEffects() -> [DockEffect] {
        revealPending = false
        phase = fullscreen ? .fullscreenHidden : .desktopPinned
        var effects: [DockEffect] = [.cancelReveal, .cancelHide, .hidePanel]
        if fullscreen {
            effects.append(.hideStrip)
            effects.append(.showTrigger)
        } else {
            effects.append(.showStrip)
        }
        return effects
    }
}
