import Foundation

/// The two settings that delete by keeping less: Privacy → Keep history for, and Usage →
/// Screenshots on disk. Picking a smaller value asks first, in the sentences below, and only when
/// something would go.
public enum KeepLess: Sendable {
    case history
    case disk
}

/// What a shorter history would delete: `Retention.preview()`.
public struct HistoryCut: Sendable, Equatable {
    public var screenshots: Int
    /// The first day still kept.
    public var before: Date

    public init(screenshots: Int, before: Date) {
        self.screenshots = screenshots
        self.before = before
    }

    /// `Delete 8,412 screenshots from before Nov 22? Timelines stay.`, or that the timelines go
    /// too when `RETENTION_KEEP_REPORTS` is off.
    public func question(
        keepsTimelines: Bool, now: Date = Date(), timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let day = Format.dayRange(from: before, to: before, now: now, timeZone: timeZone, locale: locale)
        let n = Format.count(screenshots, locale: locale)
        switch (keepsTimelines, screenshots == 1) {
        case (true, true): return L10n.format("Delete 1 screenshot from before %@? Timelines stay.", day)
        case (true, false): return L10n.format("Delete %@ screenshots from before %@? Timelines stay.", n, day)
        case (false, true): return L10n.format("Delete 1 screenshot from before %@? Its timeline goes too.", day)
        case (false, false): return L10n.format("Delete %@ screenshots from before %@? Their timelines go too.", n, day)
        }
    }
}

/// What a smaller disk limit would delete: `DiskBudget.preview()`.
public struct DiskCut: Sendable, Equatable {
    public var bytes: Int64
    /// The newest day that would go.
    public var through: Date

    public init(bytes: Int64, through: Date) {
        self.bytes = bytes
        self.through = through
    }

    /// `This deletes about 9 GB of your oldest screenshots, up to Nov 14. Your timeline stays.`
    public func question(
        now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) -> String {
        L10n.format(
            "This deletes about %@ of your oldest screenshots, up to %@. Your timeline stays.",
            size, Format.dayRange(from: through, to: through, now: now, timeZone: timeZone, locale: locale))
    }

    /// Whole gigabytes, since it says "about", and `DiskBudget`'s own figure below two.
    var size: String {
        let gib = Double(bytes) / Double(DiskBudget.bytesPerGiB)
        return gib >= 2 ? "\(Int(gib.rounded())) GB" : DiskBudget.humanBytes(bytes)
    }
}
