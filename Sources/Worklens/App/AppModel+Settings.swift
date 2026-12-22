import AppKit
import SwiftUI
import WorklensCore

/// How a Settings row reads and writes its key (#286). Every change saves at once — there are no
/// Save buttons — through the same `applySetting` the old panes used, and ends in a "Saved" toast.
extension AppModel {
    /// Why `key` cannot be changed from Settings, or nil when it can.
    func settingLock(_ key: String) -> String? {
        SettingsCopy.lockNote(configProvenance.source(of: key))
    }

    func isSettingLocked(_ key: String) -> Bool { settingLock(key) != nil }

    /// The sentence under a row: its lock, else what the loader said about a refused value.
    func settingNote(_ keys: String...) -> SettingsRowNote? {
        for key in keys {
            if let lock = settingLock(key) { return SettingsRowNote(text: lock) }
        }
        for key in keys {
            if let failure = settingsFailures[key] { return SettingsRowNote(text: failure, tone: .attention) }
        }
        return nil
    }

    /// The value `config-dump` would print for `key` — masked, when it is a secret.
    func settingValue(_ key: String) -> String {
        Config.key(named: key)?.read?(config) ?? ""
    }

    /// Writes `key`, reloads around it, and shows the check beside the row titled `label` (D7),
    /// or with `toast` says "Saved · `label`" at the foot. A refused value is kept under the row
    /// that sent it — the same sentence `worklens config set` prints — and nothing is shown.
    /// `check: false` saves without the check, for a switch turned off.
    @discardableResult
    func saveSetting(
        _ key: String, _ value: String, as label: String?, toast: Bool = false, check: Bool = true
    ) -> Bool {
        do {
            try applySetting(key, value)
            settingsFailures[key] = nil
            if toast || check {
                savedFeedback(label, toast: toast)
            } else {
                settingsSaved(label, switchedOn: false)
            }
            return true
        } catch {
            settingsFailures[key] = ConfigError.note(error)
            return false
        }
    }

    /// Two keys that are one choice — the picture-quality presets — written together.
    @discardableResult
    func saveSettings(_ pairs: [(key: String, value: String)], as label: String?) -> Bool {
        do {
            for pair in pairs { try settings.set(pair.key, pair.value) }
            Log.ui.info("settings: \(pairs.map(\.key).joined(separator: ", ")) changed")
            reloadConfig()
            for pair in pairs { settingsFailures[pair.key] = nil }
            savedFeedback(label, toast: false)
            return true
        } catch {
            if let first = pairs.first { settingsFailures[first.key] = ConfigError.note(error) }
            return false
        }
    }
}

/// What a pick that keeps less would delete right now.
enum KeepLessPreview<Cut> {
    case nothing
    case asks(Cut)
    /// It could not be worked out. The row says so and nothing is saved: saving could delete
    /// with no question.
    case unknown
}

extension AppModel {
    func historyCut(days: Int) -> KeepLessPreview<HistoryCut> {
        guard Retention.isShorter(days, than: config.retentionDays) else { return .nothing }
        var next = config
        next.retentionDays = days
        return keepLess("RETENTION_DAYS") { db in try Retention(config: next, db: db).preview() }
    }

    func diskCut(limit: Double) -> KeepLessPreview<DiskCut> {
        guard limit < config.screenshotDiskBudgetGB else { return .nothing }
        var next = config
        next.screenshotDiskBudgetGB = limit
        return keepLess("SCREENSHOT_DISK_BUDGET_GB") { db in DiskBudget(config: next, db: db).preview() }
    }

    private func keepLess<Cut>(_ key: String, _ look: (Database) throws -> Cut?) -> KeepLessPreview<Cut> {
        if let db {
            do {
                let cut = try look(db)
                settingsFailures[key] = nil
                return cut.map { .asks($0) } ?? .nothing
            } catch {
                Log.ui.warn("could not count what a smaller \(key) would delete")
            }
        }
        settingsFailures[key] = String(localized: "Daytrace couldn't check what this would delete. Try again.", comment: "Setting error")
        return .unknown
    }
}

extension AppModel {
    /// D7: the check beside the row titled `label`, or — for a change nothing on the page shows,
    /// such as connecting a way to summarize — the old "Saved · …" toast.
    private func savedFeedback(_ label: String?, toast: Bool) {
        if toast {
            settingsToast(SettingsCopy.saved(label))
        } else {
            settingsSaved(label)
        }
    }
}

extension AppModel {
    /// General's status line, from the same `MenuState` the menu draws (#286).
    var settingsStatus: SettingsStatus {
        SettingsStatus.make(
            state: state,
            firstActivity: settingsFirstCapture.flatMap {
                DayBoundaries.dayString($0) == DayBoundaries.dayString(Date()) ? $0 : nil
            },
            captureLine: menu.statusLine
        )
    }

    /// The section whose name carries the needs-you dot, and whose dot the gear carries too, or
    /// nil when nothing wants you.
    var settingsNeedsYou: SettingsSection? {
        SettingsStatus.needs(state: state).first?.section
    }

    /// Re-reads what the status line and the Access card depend on: the grants, which browsers
    /// went without an address today, and when today's first screenshot was taken. Reads only — nothing here can
    /// raise a macOS dialog (#79).
    func refreshSettingsHealth() {
        recheckPermissions()
        guard let db else { return }
        refreshBrowserURLs(db: db)
        settingsFirstCapture = (try? CaptureStore(db).firstCaptureAt(day: DayBoundaries.dayString(Date()))) ?? nil
    }

    /// Runs the remedy on the status line.
    func performSettingsRemedy(_ remedy: SettingsStatus.Remedy) {
        switch remedy {
        case let .review(target): openSettings(target)
        case let .perform(action): perform(action)
        }
    }
}

// MARK: - The data folder (A11)

extension AppModel {
    /// Why the data folder cannot be changed from Settings, or nil when it can.
    var dataFolderLock: String? {
        if case let .locked(note) = DataFolderChange.target(provenance: configProvenance, appSupportEnv: Config.appSupportEnvURL()) {
            return note
        }
        return nil
    }

    /// Usage's **Change…** and the storage fault's **Choose a folder**: a folder picker, then
    /// `DATA_DIR` written into the `.env` the app reads it from (`DataFolderChange`; it never goes
    /// to `settings.json`), then a reload, which reopens the database there. Returns what went
    /// wrong, for the caller to show where you clicked; nil when it worked or you cancelled.
    /// The path is never logged: only that the key changed.
    func chooseDataFolder() async -> String? {
        let target = DataFolderChange.target(provenance: configProvenance, appSupportEnv: Config.appSupportEnvURL())
        guard case let .file(file) = target else {
            if case let .locked(note) = target { return note }
            return nil
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = config.dataDir.deletingLastPathComponent()
        panel.message = DataFolderChange.panelMessage
        panel.prompt = DataFolderChange.panelPrompt
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        if let problem = DataFolderChange.problem(
            with: folder, current: config.dataDir, allowNonLocal: config.allowNonLocalDataDir
        ) { return problem }
        do {
            try DataFolderChange.write(path: folder.standardizedFileURL.path, to: file)
        } catch {
            return L10n.format("Daytrace could not write %@.", DataFolderChange.displayPath(file))
        }
        Log.ui.info("settings: DATA_DIR changed")
        await reloadConfigAndWait()
        if state.storageError != nil { return DataFolderChange.faultTitle }
        settingsToast(DataFolderChange.changed(folder))
        return nil
    }
}
