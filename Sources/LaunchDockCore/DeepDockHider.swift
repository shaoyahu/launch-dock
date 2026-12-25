import Foundation

/// Core logic for the opt-in "deep hide native Dock" experiment.
///
/// Every external effect (reading the target domain, reading/writing/removing the backup
/// file, running `/usr/bin/defaults` or `/usr/bin/killall`) is injected so failure modes
/// can be exercised without touching the real `com.apple.dock` preferences.
///
/// Safety invariants:
/// 1. An existing but unreadable / corrupt backup blocks enabling: it must never be
///    overwritten, because it is the only record of the user's original settings.
/// 2. Every preference write must succeed; otherwise the original values are written
///    back (rolled back) and the failure is reported.
/// 3. The backup file is removed only after all preferences were written back *and*
///    the Dock was restarted. Any failure keeps the backup so a later retry can finish.
public final class DeepDockHiderEngine {
    public struct Backup: Codable, Equatable {
        public var autohide: Bool?
        public var autohideDelay: Double?
        public var autohideTimeModifier: Double?

        public init(autohide: Bool? = nil, autohideDelay: Double? = nil, autohideTimeModifier: Double? = nil) {
            self.autohide = autohide
            self.autohideDelay = autohideDelay
            self.autohideTimeModifier = autohideTimeModifier
        }
    }

    public struct Dependencies {
        /// Snapshot of the target defaults domain (used only when creating a new backup).
        public var readDomain: () -> [String: Any]
        /// Returns nil when the backup file does not exist; throws when it exists but cannot be read.
        public var readBackupData: () throws -> Data?
        /// Persists the backup; throwing means the backup was not saved.
        public var writeBackupData: (Data) throws -> Void
        /// Removes the backup after a fully successful restore; throwing keeps it.
        public var removeBackupData: () throws -> Void
        /// Runs a helper command and returns its exit status plus combined stdout/stderr.
        public var runCommand: (_ path: String, _ arguments: [String]) -> (status: Int32, output: String)

        public init(
            readDomain: @escaping () -> [String: Any],
            readBackupData: @escaping () throws -> Data?,
            writeBackupData: @escaping (Data) throws -> Void,
            removeBackupData: @escaping () throws -> Void,
            runCommand: @escaping (_ path: String, _ arguments: [String]) -> (status: Int32, output: String)
        ) {
            self.readDomain = readDomain
            self.readBackupData = readBackupData
            self.writeBackupData = writeBackupData
            self.removeBackupData = removeBackupData
            self.runCommand = runCommand
        }
    }

    private enum BackupState {
        case missing
        case invalid(String)
        case present(Backup)
    }

    public let domainName: String
    private let dependencies: Dependencies
    public private(set) var enabled = false

    public init(domainName: String = "com.apple.dock", dependencies: Dependencies) {
        self.domainName = domainName
        self.dependencies = dependencies
    }

    public var hasPendingBackup: Bool {
        if case .missing = backupState() { return false }
        return true
    }

    @discardableResult
    public func setEnabled(_ newValue: Bool) -> String? {
        if newValue {
            if enabled { return nil }
            return enable()
        }
        if !enabled && !hasPendingBackup { return nil }
        return disable()
    }

    @discardableResult
    public func restoreIfNeeded() -> String? {
        switch backupState() {
        case .missing:
            enabled = false
            return nil
        case .invalid(let message):
            return L10n.t(.deepHideBackupUnreadableOnRestore, message)
        case .present:
            return disable()
        }
    }

    // MARK: - Enable / disable

    private func enable() -> String? {
        switch backupState() {
        case .invalid(let message):
            return L10n.t(.deepHideEnableCancelledUnreadable, message)
        case .missing:
            let backup = makeBackup(from: dependencies.readDomain())
            do {
                let data = try encode(backup)
                try dependencies.writeBackupData(data)
            } catch {
                return L10n.t(.deepHideWriteBackupFailed, describe(error))
            }
        case .present:
            // A backup left by an earlier session already holds the user's original values.
            break
        }

        // Dock computes the auto-reveal wait as `autohide-delay × autohide-time-modifier`
        // (including the temporary reveal it performs when a full-screen app hides the Dock
        // through NSApplicationPresentationOptions, e.g. Chromium's simple full-screen).
        // The modifier must stay at 1.0: writing 0 zeroed that wait and made the native Dock
        // pop up at the screen edge during full-screen apps even though the delay is 1000.
        let writes: [(String, Any)] = [
            ("autohide", true),
            ("autohide-delay", 1000.0),
            ("autohide-time-modifier", 1.0)
        ]
        for (key, value) in writes {
            if !writeDefaults(key, value: value) {
                return rollback(after: L10n.t(.deepHideWritePreferenceFailed, key))
            }
        }
        if !restartDock() {
            return rollback(after: L10n.t(.deepHideRestartFailed))
        }
        enabled = true
        return nil
    }

    private func rollback(after message: String) -> String {
        if let restoreError = restoreFromBackup() {
            return L10n.t(.deepHideRollbackFailed, message, restoreError)
        }
        return L10n.t(.deepHideRolledBack, message)
    }

    private func disable() -> String? {
        restoreFromBackup()
    }

    private func restoreFromBackup() -> String? {
        let backup: Backup
        switch backupState() {
        case .missing:
            return L10n.t(.deepHideNoBackupToRestore)
        case .invalid(let message):
            return L10n.t(.deepHideBackupCorrupt, message)
        case .present(let value):
            backup = value
        }

        var failedKeys: [String] = []
        if let value = backup.autohide {
            if !writeDefaults("autohide", value: value) { failedKeys.append("autohide") }
        } else if !deleteDefault("autohide") {
            failedKeys.append("autohide")
        }
        if let value = backup.autohideDelay {
            if !writeDefaults("autohide-delay", value: value) { failedKeys.append("autohide-delay") }
        } else if !deleteDefault("autohide-delay") {
            failedKeys.append("autohide-delay")
        }
        if let value = backup.autohideTimeModifier {
            if !writeDefaults("autohide-time-modifier", value: value) { failedKeys.append("autohide-time-modifier") }
        } else if !deleteDefault("autohide-time-modifier") {
            failedKeys.append("autohide-time-modifier")
        }

        if !failedKeys.isEmpty {
            return L10n.t(.deepHideRestorePreferencesFailed, failedKeys.joined(separator: L10n.t(.listSeparator)))
        }
        if !restartDock() {
            return L10n.t(.deepHideRestoreWrittenButRestartFailed)
        }
        do {
            try dependencies.removeBackupData()
        } catch {
            return L10n.t(.deepHideRestoreDeleteBackupFailed, describe(error))
        }
        enabled = false
        return nil
    }

    // MARK: - Preferences helpers

    private func backupState() -> BackupState {
        let data: Data?
        do {
            data = try dependencies.readBackupData()
        } catch {
            return .invalid(L10n.t(.deepHideReadFailed, describe(error)))
        }
        guard let data else { return .missing }
        do {
            let backup = try JSONDecoder().decode(Backup.self, from: data)
            return .present(backup)
        } catch {
            return .invalid(L10n.t(.deepHideParseFailed, describe(error)))
        }
    }

    private func encode(_ backup: Backup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    private func makeBackup(from domain: [String: Any]) -> Backup {
        let autohide = (domain["autohide"] as? Bool) ?? (domain["autohide"] as? NSNumber)?.boolValue
        let delay = (domain["autohide-delay"] as? NSNumber)?.doubleValue ?? (domain["autohide-delay"] as? Double)
        let modifier = (domain["autohide-time-modifier"] as? NSNumber)?.doubleValue
            ?? (domain["autohide-time-modifier"] as? Double)
        return Backup(autohide: autohide, autohideDelay: delay, autohideTimeModifier: modifier)
    }

    private func writeDefaults(_ key: String, value: Any) -> Bool {
        let flag: String
        let text: String
        if let boolValue = value as? Bool {
            flag = "-bool"
            text = boolValue ? "true" : "false"
        } else if let doubleValue = value as? Double {
            flag = "-float"
            text = String(doubleValue)
        } else if let number = value as? NSNumber {
            flag = "-float"
            text = String(number.doubleValue)
        } else {
            return false
        }
        let result = dependencies.runCommand(
            "/usr/bin/defaults",
            ["write", domainName, key, flag, text]
        )
        return result.status == 0
    }

    /// Deletes a key that did not exist before enabling. `defaults delete` exits non-zero
    /// when the key is already absent; that specific outcome is tolerated, every other
    /// failure (permissions, usage errors, ...) is a real failure.
    ///
    /// Observed CLI messages (both treated as "already absent"):
    /// - macOS 27:  `Error: Could not find key 'x' in domain 'com.apple.dock'.`
    /// - older:     `The domain/default pair of (com.apple.dock, x) does not exist`
    private func deleteDefault(_ key: String) -> Bool {
        let result = dependencies.runCommand("/usr/bin/defaults", ["delete", domainName, key])
        if result.status == 0 { return true }
        let output = result.output
        return output.localizedCaseInsensitiveContains("could not find key")
            || output.localizedCaseInsensitiveContains("does not exist")
    }

    private func restartDock() -> Bool {
        dependencies.runCommand("/usr/bin/killall", ["Dock"]).status == 0
    }

    private func describe(_ error: Error) -> String {
        (error as NSError).localizedDescription
    }
}

/// Decides whether a configuration change should apply, roll back, or skip the deep-hide toggle.
///
/// The `hasPendingBackup` input matters even when the user already turned the toggle off and
/// `lastApplied` is false: a failed enable whose rollback also failed leaves the user's original
/// preferences in the backup file, and turning the toggle off must still trigger a restore attempt.
public enum DeepHideApplyAction: Equatable {
    case none
    case enable
    case disable
}

public enum DeepHideApplyPlanner {
    public static func action(
        force: Bool,
        desired: Bool,
        lastApplied: Bool?,
        enabled: Bool,
        hasPendingBackup: Bool
    ) -> DeepHideApplyAction {
        if desired {
            return (force || lastApplied != true) ? .enable : .none
        }
        if force || lastApplied == true || enabled || hasPendingBackup {
            return .disable
        }
        return .none
    }
}
