import Foundation

/// The reader's rail: the two places the window can show (core cut, 2026-10-05).
///
/// Both are drawn from numbers: Today is one day's waterfall, Weeks is the week's grid. The
/// Settings gear sits under them and is not a place.
public enum ReaderPlace: String, Sendable, Equatable, CaseIterable, Identifiable {
    case today
    case weeks

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return L10n.string("Today")
        case .weeks: return L10n.string("Weeks")
        }
    }

    /// Thin-line SF Symbols, the rail's only marks.
    public var symbolName: String {
        switch self {
        case .today: return "sun.max"
        case .weeks: return "calendar.day.timeline.left"
        }
    }
}

/// The colour each app is drawn in. A label only: no colour here means good or bad.
///
/// Five apps are fixed because they are the ones the Claude-desktop style was drawn around; every
/// other app that reaches a top three takes a stable colour from the same muted family, picked by
/// a hash of its name so it is the same colour tomorrow.
public enum AppPalette {
    public static let others: UInt32 = 0x8E8B82
    /// Text on an app-coloured block, in both appearances.
    public static let ink: UInt32 = 0x141413

    static let fixed: [String: UInt32] = [
        "claude desktop": 0xD97757, "claude_desktop": 0xD97757,
        "google calendar": 0x039BE5, "gcal": 0x039BE5,
        "gmail": 0x33B679,
        "google meet": 0x7986CB, "gmeet": 0x7986CB,
        "zoom": 0x9E69AF,
    ]

    /// Muted, mid-light, and far enough from the fixed five to tell apart beside them.
    public static let family: [UInt32] = [0xC9A45C, 0x6BA7A0, 0xC08497, 0x8FA86A, 0x7E9CC0, 0xB8876A]

    public static func hex(forApp name: String, key appKey: String? = nil) -> UInt32 {
        if appKey == StatsAggregator.otherKey { return others }
        if let appKey, let fixed = fixed[appKey.lowercased()] { return fixed }
        let key = name.lowercased()
        if let fixed = fixed[key] { return fixed }
        // FNV-1a: `hashValue` is seeded per process, and this has to survive a relaunch.
        var hash: UInt32 = 2_166_136_261
        for byte in key.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return family[Int(hash % UInt32(family.count))]
    }

    /// The colours of apps drawn together, by app key. The first in the list keeps its usual
    /// colour (`preferring`, else `hex(forApp:key:)`); a later one whose colour is already used
    /// takes the next free one of the family, and shares its usual one only when none is left.
    /// The five fixed colours stay their own apps'. Two apps you gave one name are one app on
    /// Weeks, and one colour everywhere.
    public static func assign(
        _ apps: [(key: String, name: String)], preferring usual: [String: UInt32] = [:]
    ) -> [String: UInt32] {
        var colors: [String: UInt32] = [:]
        var byName: [String: UInt32] = [:]
        var taken = Set<UInt32>()
        for app in apps where colors[app.key] == nil {
            if let same = byName[app.name] {
                colors[app.key] = same
                continue
            }
            var color = usual[app.key] ?? hex(forApp: app.name, key: app.key)
            if taken.contains(color) {
                let start = family.firstIndex(of: color) ?? -1
                color = (1...family.count).map { family[(start + $0) % family.count] }
                    .first { !taken.contains($0) } ?? color
            }
            taken.insert(color)
            colors[app.key] = color
            byName[app.name] = color
        }
        return colors
    }
}

/// The colours one week's apps are drawn in, on Weeks and on each of its days, so an app is the
/// same colour on every page of that week.
public struct AppColors: Sendable, Equatable {
    /// App names, most time first: who keeps its colour when two want the same one.
    public var order: [String]
    public var byKey: [String: UInt32]

    public init(order: [String] = [], byKey: [String: UInt32] = [:]) {
        self.order = order
        self.byKey = byKey
    }
}

/// The words the new shell adds.
public enum ReaderShellCopy {
    public static let activeTime = L10n.string("Active time")
    public static let longestFocus = L10n.string("Longest focus block")
    public static let contextSwitches = L10n.string("Context switches")
    public static let meetings = L10n.string("Meetings")
    public static let waiting = L10n.string("Waiting")
    public static let meeting = L10n.string("Meeting")
    public static let others = L10n.string("Others")
    public static let total = L10n.string("Total")
    /// The describer's `other`: time in an app it could not name. Not `Other`, which read as the
    /// Others bar it sits inside.
    public static let unrecognised = L10n.string("Unrecognised")
    /// Active time in apps you were in too briefly for a stretch of their own: a row of Others.
    public static let shortSwitches = L10n.string("Short switches")
    public static let noActivity = L10n.string("No activity")
    public static let previousDay = L10n.string("Previous day")
    public static let nextDay = L10n.string("Next day")
    public static let previousWeek = L10n.string("Previous week")
    public static let nextWeek = L10n.string("Next week")
    /// E3: the word above the date, on today and the day before it.
    public static let today = L10n.string("Today")
    public static let yesterday = L10n.string("Yesterday")
    /// E3: the capsule beside it on any other day.
    public static let backToToday = L10n.string("Back to today")
    /// The capsule on a day a click on Weeks opened: back to that week.
    public static let backToWeek = L10n.string("Back to week")
    /// The capsule on Weeks when another week is on screen.
    public static let backToThisWeek = L10n.string("Back to this week")
    public static let todayNothing = L10n.string("Nothing recorded on this day yet.")
    public static let weekNothing = L10n.string("Nothing recorded in this week yet.")
    public static let pastDayNothing = L10n.string("Nothing recorded on this day.")
    public static let pastWeekNothing = L10n.string("Nothing recorded in this week.")
    /// Under an empty Today or this week's empty Weeks while capture is running: nothing is
    /// asked of you, so the page says so rather than leaving you to look for a step.
    public static let fillsInByItself = L10n.string(
        "There is nothing else to do here. Daytrace records on its own from now on, and what you work on shows up in about a minute.")

    /// An empty page's own sentence. Only a day or a week still running says `yet`: nothing more
    /// is coming to one that is over.
    public static func nothing(
        _ selection: ReaderSelection, now: Date = Date(), timeZone: TimeZone = .current
    ) -> String {
        let running = ReaderTick.holdsToday(
            selection, today: DayBoundaries.dayString(now, timeZone: timeZone), timeZone: timeZone)
        switch selection {
        case .day: return running ? todayNothing : pastDayNothing
        case .week: return running ? weekNothing : pastWeekNothing
        }
    }

    /// What the reader calls an app: its own name, or `Unrecognised` for the describer's `other`.
    public static func appName(_ key: String, labels: TimelineLabels) -> String {
        key == StatsAggregator.otherKey ? unrecognised : labels.app(key)
    }

    /// The line under an empty page: that it fills in by itself, or the one thing in the way.
    /// Nil for a day or a week that is over, where nothing more is coming. A nil selection is
    /// a reader with no days at all, which is always now.
    public static func emptyDetail(
        selection: ReaderSelection?,
        setup: SetupProgress,
        scheduler: SchedulerState,
        now: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        switch selection {
        case nil:
            break
        case let .day(day):
            guard day == DayBoundaries.dayString(now, timeZone: timeZone) else { return nil }
        case let .week(monday):
            let week = ISOWeek.parse(monday, timeZone: timeZone)
                ?? ISOWeek.containing(dayString: monday, timeZone: timeZone)
            guard week != nil, week == ISOWeek.containing(now, timeZone: timeZone) else { return nil }
        }
        return SampleWeekHandoff.inTheWay(
            setup: setup, scheduler: scheduler, now: now, timeZone: timeZone, locale: locale
        ) ?? fillsInByItself
    }

    /// `Tuesday, 22 September`, in the viewer's own order and language.
    public static func dayTitle(
        _ day: String, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        guard let start = DayBoundaries.range(day: day, timeZone: timeZone)?.start else { return day }
        return dayTitleFormatter(timeZone: timeZone, locale: locale).string(from: start)
    }

    private static func dayTitleFormatter(timeZone: TimeZone, locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }

    /// The titles the widest day can have, for the slot the date stands in: every weekday in
    /// every month, on two-digit days.
    public static func dayTitleSamples(locale: Locale = .current) -> [String] {
        let written = DayBoundaries.formatter(.current)
        let title = dayTitleFormatter(timeZone: .current, locale: locale)
        return (1...12).flatMap { month in
            (22...28).map { day in
                let day = String(format: "2026-%02d-%02d", month, day)
                return written.date(from: day).map(title.string(from:)) ?? day
            }
        }
    }

    /// What `Active time` and `Context switches` count. A switch is a change of app: moving
    /// between two tasks in one app is not one (`StatsAggregator.switchPairs`).
    public static let activeTimeMeaning = L10n.string("Time you were at your Mac or in a meeting.")
    public static let contextSwitchesMeaning = L10n.string("Times you moved from one app to another.")
    /// `09:30-10:45 in Claude Desktop`. `skips` when the block is shorter than its clock times,
    /// because short switches to other apps inside it are not counted.
    public static func focusWhen(_ range: String, app: String, skips: Bool = false) -> String {
        skips
            ? L10n.format("%1$@ in %2$@, not counting short switches to other apps", range, app)
            : L10n.format("%1$@ in %2$@", range, app)
    }
    /// What the Meetings bar counts, on its card.
    public static let meetingsMeaning = L10n.string("Meeting time with no app on screen.")
    /// The same, in the detail window, whose list has the meetings whole.
    public static let meetingsNote = L10n.string(
        "Only meeting time with no app on screen. The list shows whole meetings.")
    /// What the Waiting bar is, on its card.
    static func waitingMeaning(back: Date?, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        guard let back, back > now else {
            return L10n.string("Daytrace recorded this time and has not summarized it yet. It moves into your apps when summaries return.")
        }
        let when = Format.clockOrDay(back, now: now, timeZone: timeZone, locale: locale)
        return Format.isSameDay(back, now, timeZone: timeZone)
            ? L10n.format("Daytrace recorded this time and has not summarized it yet. It moves into your apps when summaries return at %@.", when)
            : L10n.format("Daytrace recorded this time and has not summarized it yet. It moves into your apps when summaries return %@.", when)
    }
    /// The same, as the one line of each stretch in the detail window.
    static func waitingMoment(back: Date?, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        guard let back, back > now else { return L10n.string("Recorded, and waiting for a summary.") }
        return L10n.format(
            "Recorded, and waiting for a summary until %@.",
            Format.clockOrDay(back, now: now, timeZone: timeZone, locale: locale))
    }
    /// The detail window's line under the strip, opened from the fact.
    public static func focusMarked(_ range: String) -> String {
        L10n.format("Your longest focus block, %@.", range)
    }

    /// `42% of your active time`.
    public static func share(_ percent: Int) -> String {
        L10n.format("%lld%% of your active time", percent)
    }

    /// `Open Mon 21`, for VoiceOver on a week's day header.
    public static func openDay(_ label: String) -> String {
        L10n.format("Open %@", label)
    }

    /// `3 more apps`, for the row that stands for the apps the stats did not name one by one.
    public static func moreApps(_ count: Int) -> String {
        L10n.plural(count: count, one: "%lld more app", other: "%lld more apps")
    }

    /// `6 more`, for the row under the apps a card on Weeks names, beside their minutes.
    public static func more(_ count: Int) -> String {
        L10n.format("%lld more", count)
    }

    /// `Also 09:00-09:20`, on a Weeks card: the block's time a meeting left no room to draw.
    public static func also(_ times: String) -> String {
        L10n.format("Also %@", times)
    }
}
