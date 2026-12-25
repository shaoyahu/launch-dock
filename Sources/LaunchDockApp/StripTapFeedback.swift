import SwiftUI

/// Click acknowledgement shared by the interactive strip and its click-through magnification
/// overlay. Both layers render the same tile, so the pressed scale/dim must be driven by one
/// state: hiding the base artwork during magnification must never hide the click feedback.
final class StripTapFeedbackModel: ObservableObject {
    /// How long the pressed state is held before the spring release, matching the Launchpad
    /// tile pulse and long enough to be visible while a slow app is launching.
    static let pulseHold: TimeInterval = 0.16

    @Published private(set) var pulsingKey: String?

    private var resetWork: DispatchWorkItem?

    func trigger(key: String) {
        resetWork?.cancel()
        pulsingKey = key
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pulsingKey == key else { return }
            self.resetWork = nil
            self.pulsingKey = nil
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pulseHold, execute: work)
    }

    func reset() {
        resetWork?.cancel()
        resetWork = nil
        if pulsingKey != nil {
            pulsingKey = nil
        }
    }

    deinit {
        resetWork?.cancel()
    }
}

/// Tap feedback for a strip tile identified by `key`: fires the action immediately and plays a
/// quick shrink + dim followed by a bouncy restore. The same modifier is applied by the
/// magnification overlay's copy of the tile, so the overlay visibly pulses even while the base
/// strip's artwork is hidden.
struct StripTileTapFeedbackModifier: ViewModifier {
    @ObservedObject var feedback: StripTapFeedbackModel
    let key: String
    let action: () -> Void

    func body(content: Content) -> some View {
        let pulsing = feedback.pulsingKey == key
        return content
            .scaleEffect(pulsing ? 0.80 : 1)
            .opacity(pulsing ? 0.58 : 1)
            .animation(
                pulsing ? .easeOut(duration: 0.05) : .spring(response: 0.30, dampingFraction: 0.50),
                value: pulsing
            )
            .onTapGesture {
                feedback.trigger(key: key)
                action()
            }
    }
}

extension View {
    /// Uses shared strip feedback when a model/key is supplied; otherwise falls back to the
    /// self-contained per-tile feedback used by Launchpad grid tiles.
    @ViewBuilder
    func dockTileTapFeedback(
        feedback: StripTapFeedbackModel?,
        key: String?,
        action: @escaping () -> Void
    ) -> some View {
        if let feedback, let key {
            modifier(StripTileTapFeedbackModifier(feedback: feedback, key: key, action: action))
        } else {
            dockTileTapFeedback(action)
        }
    }
}
