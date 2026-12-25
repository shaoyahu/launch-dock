import AppKit
import Combine
import Sparkle

enum AppVersion {
    /// Marketing version shown in Settings (CFBundleShortVersionString).
    static var short: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—"
    }

    /// Machine-readable build number Sparkle compares (CFBundleVersion).
    static var build: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
    }
}

/// Thin wrapper around Sparkle's standard updater controller.
///
/// The feed and EdDSA public key live in Info.plist (written by `scripts/build_app.sh`).
/// Unbundled development runs (`swift run LaunchDock`) have no Info.plist feed, so the
/// updater stays disabled there instead of logging Sparkle configuration errors.
///
/// Sparkle's controller is main-actor isolated; LaunchDock calls it from main-thread
/// AppKit/SwiftUI entry points, so the calls hop through `MainActor.assumeIsolated`.
final class UpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    let isAvailable: Bool

    private let controller: SPUStandardUpdaterController?
    private var cancellables: Set<AnyCancellable> = []
    private var started = false

    init() {
        let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
        let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        if Bundle.main.bundleURL.pathExtension == "app",
           let feedURL, !feedURL.isEmpty,
           let publicKey, !publicKey.isEmpty {
            self.controller = MainActor.assumeIsolated {
                SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            }
            self.isAvailable = true
        } else {
            self.controller = nil
            self.isAvailable = false
        }
        observeCanCheckForUpdates()
    }

    private func observeCanCheckForUpdates() {
        guard let controller else { return }
        MainActor.assumeIsolated {
            controller.updater.publisher(for: \.canCheckForUpdates)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] value in
                    self?.canCheckForUpdates = value
                }
                .store(in: &cancellables)
        }
    }

    /// Starts Sparkle's automatic check cycle. Called after the app finishes launching so the
    /// first-run dock-import prompt appears before any update alert.
    func start() {
        guard let controller, !started else { return }
        started = true
        MainActor.assumeIsolated {
            controller.startUpdater()
        }
    }

    func checkForUpdates() {
        guard let controller, isAvailable else { return }
        MainActor.assumeIsolated {
            NSApp.activate(ignoringOtherApps: true)
            controller.checkForUpdates(nil)
        }
    }
}
