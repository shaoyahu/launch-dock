import Foundation

/// System applications whose Dock behavior differs from ordinary third-party apps.
public enum SystemApps {
    /// Finder is the one macOS app that lives outside the regular application folders.
    public static let finderBundleID = "com.apple.finder"
    public static let finderPath = "/System/Library/CoreServices/Finder.app"

    public static var finderBundleURL: URL {
        URL(fileURLWithPath: finderPath, isDirectory: true)
    }

    public static func isFinder(_ bundleID: String) -> Bool {
        bundleID == finderBundleID
    }

    /// macOS 26's system launcher app ("Apps", the Launchpad successor). LaunchDock is a
    /// launcher itself, so this app is kept out of the app library and native-Dock imports.
    public static let nativeLauncherBundleID = "com.apple.apps.launcher"
    public static let excludedLibraryBundleIDs: Set<String> = [nativeLauncherBundleID]

    public static func isNativeLauncher(_ bundleID: String) -> Bool {
        bundleID == nativeLauncherBundleID
    }

    /// Finder is always running and ignores plain activation when it has no open window.
    /// Routing clicks through LaunchServices' reopen event (`openApplication`) brings existing
    /// windows forward and opens a window when none is visible.
    public static func requiresReopen(_ bundleID: String) -> Bool {
        isFinder(bundleID)
    }

    /// Finder cannot be hidden or quit like a regular app; menus must not offer the actions.
    public static func supportsHideQuit(_ bundleID: String) -> Bool {
        !isFinder(bundleID)
    }
}
