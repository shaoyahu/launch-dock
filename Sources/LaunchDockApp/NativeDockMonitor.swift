import Foundation
import AppKit
import LaunchDockCore

/// Tracks whether an auto-hidden native Dock is currently revealed.
///
/// Public APIs do not expose the native Dock's auto-hide reveal state directly, so this mirrors
/// the system behavior: touching the Dock's physical screen edge reveals it, and it stays
/// revealed while the pointer is in its edge band; after the pointer leaves, a short delay lets
/// the native Dock hide again before LaunchDock reclaims the band. The poll is a very cheap
/// `NSEvent.mouseLocation` read and only runs while the native Dock has auto-hide enabled.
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
            // Toggling auto-hide on: evaluate immediately so an already-hovered edge starts
            // reusing the revealed reservation without a poll interval delay.
            evaluate(immediateHide: true)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancelHide()
        revealed = false
    }

    private func evaluate(immediateHide: Bool = false) {
        guard prefs.autohide, !suppressed, let screen = primaryScreen() else { return }
        let pointer = NSEvent.mouseLocation
        if !revealed {
            if NativeDockReveal.shouldReveal(pointer: pointer, screen: screen, prefs: prefs) {
                revealed = true
                cancelHide()
                onChange?()
            }
            return
        }
        if NativeDockReveal.shouldHold(pointer: pointer, screen: screen, prefs: prefs) {
            cancelHide()
            return
        }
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
