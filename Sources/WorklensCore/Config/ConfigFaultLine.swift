import Foundation

/// A6: what the degraded menu's header says under "Configuration error": which settings need
/// fixing, in words, never a key or a file path (`docs/copy.md`).
///
/// `ConfigError.sentences` carry the key and the file (`CAPTURE_INTERVAL_SECONDS: expected an
/// integer, got "6o" (in /Users/…/.env)`), which is right for the Settings banner and
/// `config-dump` and wrong for a menu. The registry has no human label for a key, so the few a
/// person is likely to have typed by hand get one here; any other key is counted instead.
public enum ConfigFaultLine {
    /// The setting a key is, in words, or nil for a key without a short name.
    public static func label(_ key: String) -> String? {
        switch key {
        case "CAPTURE_INTERVAL_SECONDS": return L10n.string("Capture interval")
        case "MEETING_CAPTURE_INTERVAL_SECONDS": return L10n.string("Meeting capture interval")
        case "CAPTURE_IDLE_SECONDS": return L10n.string("Idle time")
        case "CAPTURE_ON_BATTERY": return L10n.string("Capture on battery")
        case "CAPTURE_SOURCE": return L10n.string("Capture source")
        case "DAILY_BUDGET_USD": return L10n.string("Daily budget")
        case "SCREENSHOT_DISK_BUDGET_GB": return L10n.string("Screenshot disk budget")
        case "RETENTION_DAYS": return L10n.string("History length")
        case "DATA_DIR": return L10n.string("Data folder")
        case "SUMMARY_PROVIDERS": return L10n.string("Summary order")
        case "REPORT_LANGUAGE": return L10n.string("Summary language")
        case "PAUSE_REMINDER_HOURS": return L10n.string("Pause reminder")
        case "CONTEXT_SYNC_MINUTES": return L10n.string("Sync interval")
        case "AUTO_UPDATE_POLL_MINUTES": return L10n.string("Update checks")
        case "LOG_LEVEL": return L10n.string("Log level")
        default: return nil
        }
    }

    /// `Capture interval needs fixing`, `Capture interval and daily budget need fixing`, or,
    /// when a key has no short name or there are more than two, `3 settings need fixing`. Nil
    /// when the load named no key at all (an error that was not a `ConfigError`).
    public static func subtitle(keys: [String], locale: Locale = Format.fixed) -> String? {
        guard !keys.isEmpty else { return nil }
        let labels = keys.compactMap(label)
        if labels.count == keys.count {
            if labels.count == 1 { return L10n.format("%@ needs fixing", labels[0]) }
            if labels.count == 2 {
                return L10n.format("%@ and %@ need fixing", labels[0], labels[1].lowercased(with: locale))
            }
        }
        return keys.count == 1
            ? L10n.string("One setting needs fixing")
            : L10n.format("%@ settings need fixing", Format.count(keys.count, locale: locale))
    }
}
