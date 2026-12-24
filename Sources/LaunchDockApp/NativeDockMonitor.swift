import Foundation
import AppKit
import LaunchDockCore

/// Tracks whether an auto-hidden native Dock is actually revealed.
///
/// Public APIs do not publish a single "Dock reveal" flag, but the Dock's bar window in the
/// window list (`CGWindowListCopyWindowInfo(.optionAll)`) is flagged on-screen only while the
/// Dock is actually showing; a hidden auto-hide Dock stays listed with `isOnscreen == false`.
/// The monitor waits for that real signal before telling LaunchDock to move up, so merely
/// touching the edge (or moving the pointer down while the Dock stays hidden) never shifts
/// LaunchDock. Only if observation is unavailable does it keep a last-confirmed revealed state
/// alive while the pointer remains in the Dock band; it never reveals on pointer proximity alone.
final class NativeDockMonitor {
    static let pollInterval: TimeInterval = 0.08
    static let hideDelay: TimeInterval = 0.35

    private let screensProvider: () -> [ScreenGeometry]
    private var prefs: NativeDockPrefs = .defaults
    private var suppressed = false
    private var timer: Timer?
    private var hideWork: DispatchWorkItem?
    private(set) var revealed = false
    var onChange: (() -> Void)?

    init(screensProvider: @escaping () -> [ScreenGeometry]) {
        self.screensProvider = screensProvider
    }

    deinit {
        stop()
    }

    /// Called whenever native Dock preferences, display geometry or deep-hide state changes.
    func update(prefs newPrefs: NativeDockPrefs, suppressed newSuppressed: Bool) {
        let wasActive = prefs.autohide && !suppressed
        let active = newPrefs.autohide && !newSuppressed
        prefs = newPrefs
        suppressed = newSuppressed
        if !active {
            timer?.invalidate()
            timer = nil
            cancelHide()
            if revealed {
                revealed = false
                onChange?()
            }
            return
        }
        if timer == nil {
            let next = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                self?.evaluate()
            }
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
        if wasActive {
            evaluate()
        } else {
            // Toggling auto-hide on: read the real Dock state once so an already-revealed Dock
            // still reserves its band immediately.
            evaluate(immediateHide: true, forceObserve: true)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancelHide()
        revealed = false
    }

    private func evaluate(immediateHide: Bool = false, forceObserve: Bool = false) {
        guard prefs.autohide, !suppressed, let screen = primaryScreen() else { return }
        let pointer = NSEvent.mouseLocation
        let atEdge = NativeDockReveal.shouldReveal(pointer: pointer, screen: screen, prefs: prefs)
        let pointerInBand = NativeDockReveal.shouldHold(pointer: pointer, screen: screen, prefs: prefs)
        // Poll real Dock visibility while the pointer could reveal it, while it is already
        // confirmed revealed (to notice when it hides), or once right after auto-hide turns on.
        let observed: Bool?
        if revealed || forceObserve || atEdge {
            observed = observedDockRevealed(screen)
        } else {
            observed = nil
        }
        if let next = NativeDockRevealPolicy.resolve(
            observed: observed,
            currentRevealed: revealed,
            atEdge: atEdge,
            pointerInBand: pointerInBand
        ) {
            cancelHide()
            if next != revealed {
                revealed = next
                onChange?()
            }
            return
        }
        // Policy returned nil: observation was unavailable and the pointer left the band of a
        // previously confirmed revealed Dock. Release after the short grace delay.
        if immediateHide {
            cancelHide()
            if revealed {
                revealed = false
                onChange?()
            }
            return
        }
        guard hideWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.hideIfStillOutside()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideDelay, execute: work)
    }

    /// Real native Dock reveal state from public window-list metadata, or nil when the Dock bar
    /// window cannot be identified (callers then keep the last confirmed state instead of guessing).
    private func observedDockRevealed(_ screen: ScreenGeometry) -> Bool? {
        let dockPID = dockProcessIdentifier()
        guard let windows = WindowListSnapshot.snapshots(options: [.optionAll]) else { return nil }
        return NativeDockWindowProbe.revealed(windows: windows, dockPID: dockPID, screen: screen)
    }

    private func dockProcessIdentifier() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
    }

    private func hideIfStillOutside() {
        hideWork = nil
        guard prefs.autohide, !suppressed, let screen = primaryScreen() else {
            if revealed {
                revealed = false
                onChange?()
            }
            return
        }
        let pointer = NSEvent.mouseLocation
        guard !NativeDockReveal.shouldHold(pointer: pointer, screen: screen, prefs: prefs) else { return }
        if revealed {
            revealed = false
            onChange?()
        }
    }

    private func cancelHide() {
        hideWork?.cancel()
        hideWork = nil
    }

    private func primaryScreen() -> ScreenGeometry? {
        let screens = screensProvider()
        return screens.first(where: { $0.isPrimary }) ?? screens.first
    }
}
