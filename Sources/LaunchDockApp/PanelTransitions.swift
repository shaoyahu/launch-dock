import SwiftUI
import AppKit
import LaunchDockCore

enum PanelPresenceStyle: Equatable {
    case standard
    /// Full-screen Spaces: slide straight out of the edge with the native Dock's quick cadence.
    case fullscreenFast
}

/// Presence flag shared between an AppKit-hosted panel and its SwiftUI content.
/// The panel window keeps its final, hit-testable frame; only the content inside animates.
final class PanelPresentation: ObservableObject {
    @Published var isShown = false
    /// Selects the quick full-screen slide for this panel's show/hide transitions.
    @Published var style: PanelPresenceStyle = .standard
}

/// Shared timing for the edge panels and their transient content.
enum PanelMotion {
    static let stripShow = Animation.spring(response: 0.22, dampingFraction: 0.90)
    static let stripHide = Animation.easeIn(duration: 0.14)
    /// Full-screen edge reveal: a flat, quick slide without the desktop spring/scale settle.
    static let fullscreenStripShow = Animation.easeOut(duration: 0.12)
    static let fullscreenStripHide = Animation.easeIn(duration: 0.08)
    static let panelShow = Animation.spring(response: 0.24, dampingFraction: 0.90)
    static let panelHide = Animation.easeIn(duration: 0.16)
    static let contentSwap = Animation.spring(response: 0.26, dampingFraction: 0.86)
    static let quickSwap = Animation.easeOut(duration: 0.18)
    static let indicator = Animation.spring(response: 0.24, dampingFraction: 0.72)
    static let dropHighlight = Animation.easeOut(duration: 0.14)
    /// Strip item insert/remove/reorder: slides the remaining cells and smoothly changes length.
    static let stripLayout = Animation.spring(response: 0.30, dampingFraction: 0.86)
    /// Launchpad grid item insert/remove/reorder (folder creation, adding to a folder, sorting).
    static let libraryLayout = Animation.spring(response: 0.28, dampingFraction: 0.86)
    static let reducedMotionFade = Animation.easeOut(duration: 0.10)

    /// Duration of the AppKit strip window frame animation, matched to `stripLayout`.
    static let stripResizeDuration: TimeInterval = 0.26
    /// Short pause before a Launchpad tile launches its app so the press pulse is visible
    /// before the panel starts dismissing.
    static let launchTapDelay: TimeInterval = 0.18

    /// A hosted panel window is ordered in on an invisible first frame; flip the presence flag on the
    /// next display cycle so SwiftUI animates from that committed hidden state instead of coalescing
    /// the initial value change into a no-op.
    static let showCommitDelay: TimeInterval = 0.02

    /// Outward offset used as the starting position of a full-screen panel's quick slide.
    static let fullscreenSlideDistance: CGFloat = 20

    /// Time allowed for the hide animation before AppKit orders the window out.
    static let stripHideDuration: TimeInterval = 0.16
    static let fullscreenStripHideDuration: TimeInterval = 0.09
    static let panelHideDuration: TimeInterval = 0.18
    static let reducedMotionHideDuration: TimeInterval = 0.11

    static func hideDuration(
        forPanel: Bool,
        reduceMotion: Bool,
        style: PanelPresenceStyle = .standard
    ) -> TimeInterval {
        if reduceMotion { return reducedMotionHideDuration }
        if !forPanel && style == .fullscreenFast { return fullscreenStripHideDuration }
        return forPanel ? panelHideDuration : stripHideDuration
    }
}

extension Edge {
    /// Outward offset used as the starting position of a panel's slide-in transition.
    func panelTransitionOffset(distance: CGFloat) -> CGSize {
        switch self {
        case .left: return CGSize(width: -distance, height: 0)
        case .right: return CGSize(width: distance, height: 0)
        case .top: return CGSize(width: 0, height: -distance)
        case .bottom: return CGSize(width: 0, height: distance)
        }
    }

    /// Scale anchor pinned to the screen edge so the panel grows out of that edge.
    var panelTransitionAnchor: UnitPoint {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }
}

private struct PanelPresenceModifier: ViewModifier {
    @ObservedObject var presentation: PanelPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let edge: Edge
    let slideDistance: CGFloat
    let hiddenScale: CGFloat
    let showAnimation: Animation
    let hideAnimation: Animation

    private var fast: Bool { presentation.style == .fullscreenFast }

    func body(content: Content) -> some View {
        let slide = fast ? PanelMotion.fullscreenSlideDistance : slideDistance
        let scale = fast ? 1 : hiddenScale
        let show = fast ? PanelMotion.fullscreenStripShow : showAnimation
        let hide = fast ? PanelMotion.fullscreenStripHide : hideAnimation
        return content
            .opacity(presentation.isShown ? 1 : 0)
            .scaleEffect(
                presentation.isShown || reduceMotion ? 1 : scale,
                anchor: edge.panelTransitionAnchor
            )
            .offset(
                presentation.isShown || reduceMotion
                    ? .zero
                    : edge.panelTransitionOffset(distance: slide)
            )
            .allowsHitTesting(presentation.isShown)
            .animation(
                reduceMotion ? PanelMotion.reducedMotionFade : (presentation.isShown ? show : hide),
                value: presentation.isShown
            )
    }
}

extension View {
    /// Fade + slide + settle transition for SwiftUI content hosted in an edge `NSPanel`.
    /// With Reduce Motion enabled it degrades to a short opacity fade without movement.
    func panelPresence(
        _ presentation: PanelPresentation,
        edge: Edge,
        slideDistance: CGFloat,
        hiddenScale: CGFloat,
        show: Animation,
        hide: Animation
    ) -> some View {
        modifier(
            PanelPresenceModifier(
                presentation: presentation,
                edge: edge,
                slideDistance: slideDistance,
                hiddenScale: hiddenScale,
                showAnimation: show,
                hideAnimation: hide
            )
        )
    }
}
