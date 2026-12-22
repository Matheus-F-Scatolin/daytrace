import Foundation

/// UX 18: the month that unfolds under the date on Today and under the week on Weeks.
///
/// Which days can be opened, where the square stands, where an arrow key takes it and how far ‹ ›
/// turn, all on `YYYY-MM-DD` strings, so the view only draws. Days are calendar days with no
/// timezone in them: the sums run in UTC, where every day has 24 hours.
public struct ReaderMonth: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        /// Today: a square on one day.
        case day
        /// Weeks: whole weeks, named by their Monday.
        case week
    }

    public enum Arrow: Sendable, Equatable {
        case left, right, up, down

        var days: Int {
            switch self {
            case .left: return -1
            case .right: return 1
            case .up: return -7
            case .down: return 7
            }
        }
    }

    public struct Cell: Sendable, Equatable, Identifiable {
        public var day: String
        /// Nil for the days of the months either side, which only Weeks writes out.
        public var number: Int?
        /// Something was recorded, so a click opens it.
        public var opens: Bool
        public var isToday: Bool
        public var row: Int
        public var column: Int
        public var id: String { day }
    }

    public static let columns = 7
    /// The most rows a month can take; the card keeps room for them all, so it never changes size.
    public static let rows = 6

    public let mode: Mode
    public let today: String
    /// The day the square is on, or the Monday of the week it is on.
    public private(set) var cursor: String
    /// `YYYY-MM`.
    public private(set) var month: String
    private var days: Set<String>
    private var mondays: Set<String>
    private var oldest: String
    private var newest: String

    public init(mode: Mode, selected: String, recorded: [String], today: String) {
        self.mode = mode
        self.today = today
        cursor = mode == .week ? Self.monday(of: selected) : selected
        month = Self.month(of: mode == .week ? Self.shift(Self.monday(of: selected), by: 3) : selected)
        (days, mondays, oldest, newest) = ([], [], selected, selected)
        setRecorded(recorded)
    }

    /// The days there are, once all of them have been read. The square and the month stay put.
    public mutating func setRecorded(_ recorded: [String]) {
        days = Set(recorded)
        mondays = Set(recorded.map(Self.monday))
        oldest = recorded.min() ?? cursor
        newest = recorded.max() ?? cursor
    }

    // MARK: The grid

    /// The month's days, Monday first, with the days either side that fill its weeks.
    public var cells: [Cell] {
        var cells: [Cell] = []
        var start = Self.monday(of: month + "-01")
        var row = 0
        while Self.month(of: start) <= month, row < Self.rows {
            for column in 0..<Self.columns {
                let day = Self.shift(start, by: column)
                let inMonth = Self.month(of: day) == month
                cells.append(Cell(
                    day: day,
                    number: inMonth || mode == .week ? Int(day.suffix(2)) : nil,
                    opens: mode == .week ? mondays.contains(start) : inMonth && days.contains(day),
                    isToday: day == today && (inMonth || mode == .week),
                    row: row, column: column
                ))
            }
            start = Self.shift(start, by: Self.columns)
            row += 1
        }
        return cells
    }

    /// The cell the square stands on: nil when the month turned away from it.
    public var cursorCell: Cell? { cells.first { $0.day == cursor && $0.number != nil } }

    /// What a click on `day` opens: the day, or its week's Monday. Nil on a day with nothing.
    public func pick(_ day: String) -> String? {
        switch mode {
        case .day: return days.contains(day) ? day : nil
        case .week:
            let monday = Self.monday(of: day)
            return mondays.contains(monday) ? monday : nil
        }
    }

    // MARK: Moving

    public func canTurn(by months: Int) -> Bool {
        let next = Self.month(month, shiftedBy: months)
        return next >= Self.month(of: oldest) && next <= Self.month(of: newest)
    }

    /// ‹ ›: another month, with the square left where it is. False at the ends.
    @discardableResult
    public mutating func turn(by months: Int) -> Bool {
        guard canTurn(by: months) else { return false }
        month = Self.month(month, shiftedBy: months)
        return true
    }

    /// An arrow key: the next day that way with something in it, or the next week, turning the
    /// month with it. False when there is none.
    @discardableResult
    public mutating func move(_ arrow: Arrow) -> Bool {
        let jump = mode == .week ? (arrow.days < 0 ? -7 : 7) : arrow.days
        var next = cursor
        while true {
            let from = next
            next = Self.shift(from, by: jump)
            // Only the end it is heading for stops it: today, with nothing in it yet, can stand
            // past the newest day and still has every day behind it.
            guard jump < 0 ? next < from && next >= Self.monday(of: oldest) : next > from && next <= newest
            else { return false }
            guard mode == .week ? mondays.contains(next) : days.contains(next) else { continue }
            cursor = next
            month = Self.month(of: mode == .week ? Self.shift(next, by: 3) : next)
            return true
        }
    }

    // MARK: Words

    /// `August 2026`, in the viewer's language.
    public func title(locale: Locale = .autoupdatingCurrent) -> String {
        guard let date = Self.date(month + "-01") else { return month }
        let formatter = DateFormatter()
        formatter.timeZone = Self.utc
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: date)
    }

    /// `M T W T F S S`, Monday first, in the viewer's language.
    public static func weekdayLetters(locale: Locale = .autoupdatingCurrent) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        return Array(letters[1...]) + [letters[0]]
    }

    /// What VoiceOver says of a cell: the whole date, or the week it opens.
    public func spoken(_ day: String, locale: Locale = .autoupdatingCurrent) -> String {
        if mode == .week, let week = ISOWeek.containing(dayString: day, timeZone: Self.utc) {
            return DayTitle.week(week, timeZone: Self.utc, locale: locale)
        }
        return ReaderShellCopy.dayTitle(day, timeZone: Self.utc, locale: locale)
    }

    // MARK: Days as strings

    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    private static func date(_ day: String) -> Date? { DayBoundaries.range(day: day, timeZone: utc)?.start }

    static func shift(_ day: String, by days: Int) -> String {
        ReaderPaging.day(day, offsetBy: days, timeZone: utc)
    }

    static func monday(of day: String) -> String {
        ISOWeek.containing(dayString: day, timeZone: utc)?.start ?? day
    }

    static func month(of day: String) -> String { String(day.prefix(7)) }

    static func month(_ month: String, shiftedBy months: Int) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return month }
        let count = parts[0] * 12 + parts[1] - 1 + months
        return String(format: "%04d-%02d", count / 12, count % 12 + 1)
    }
}
