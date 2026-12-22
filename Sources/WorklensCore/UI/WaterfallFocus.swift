import Foundation

/// E6: the bar Today opens on when you click through from a block or a meeting on Weeks.
///
/// A week's top apps are not a day's: the Weeks grid colours by the week's three biggest apps,
/// and the day's waterfall names only that day's three. So the app you clicked can sit inside
/// the day's Others bar, and an Others block on Weeks has no bar of its own. Both open on the
/// bar that holds the app, with its row in Others picked out when that is where it is.
public struct WaterfallFocus: Sendable, Equatable {
    public enum Target: Sendable, Equatable {
        /// An app, by the name the reader shows it under.
        case app(String)
        /// The day's Meetings bar: what a meeting chip opens.
        case meetings
    }

    /// The day to open, `yyyy-MM-dd`.
    public var day: String
    public var target: Target
    /// The block or meeting that was clicked. Nil when a whole day was opened on a bar.
    public var stretch: Stretch?

    /// UX 26: the time the clicked block or meeting covers, and what it says, so the day opens
    /// on that moment and not only on its app.
    public struct Stretch: Sendable, Equatable {
        public var start: Date
        public var end: Date
        /// A meeting's title; nil for a block.
        public var title: String?
        /// What you were doing in it, when Weeks had a sentence for it.
        public var text: String?

        public init(start: Date, end: Date, title: String? = nil, text: String? = nil) {
            self.start = start
            self.end = end
            self.title = title
            self.text = text
        }

        /// `14:30-15:30` for a block, `10:15 Weekly sync` for a meeting.
        public func heading(timeZone: TimeZone, locale: Locale = Format.fixed) -> String {
            let from = Format.clock(start, timeZone: timeZone, locale: locale)
            if let title { return from + " " + title }
            return from + "-" + Format.clock(end, timeZone: timeZone, locale: locale)
        }
    }

    public init(day: String, target: Target, stretch: Stretch? = nil) {
        self.day = day
        self.target = target
        self.stretch = stretch
    }

    /// A click on a block, whose times are minutes of its day.
    public init?(day: String, block: WeekCalendar.Block, timeZone: TimeZone) {
        guard let target = block.focusTarget else { return nil }
        self.init(day: day, target: target, stretch: Self.stretch(
            day: day, from: block.start, to: block.end, title: nil, text: block.summary, timeZone: timeZone
        ))
    }

    /// A click on a meeting.
    public init(day: String, meeting: WeekCalendar.Meeting, timeZone: TimeZone) {
        self.init(day: day, target: .meetings, stretch: Self.stretch(
            day: day, from: meeting.start, to: meeting.end, title: meeting.title, text: meeting.summary,
            timeZone: timeZone
        ))
    }

    private static func stretch(
        day: String, from: Double, to: Double, title: String?, text: String?, timeZone: TimeZone
    ) -> Stretch? {
        guard let start = DayBoundaries.range(day: day, timeZone: timeZone)?.start else { return nil }
        return Stretch(
            start: start.addingTimeInterval(from * 60), end: start.addingTimeInterval(to * 60),
            title: title, text: text
        )
    }
}

extension Waterfall {
    /// Which bar a focus opens, and the Others row to pick out when the app is inside Others.
    /// Nil when the day has no bar for it (a meeting on a day with no Meetings bar, because the
    /// call app on screen already counts its minutes): the day then opens with nothing pinned.
    public func bar(for target: WaterfallFocus.Target) -> (index: Int, highlight: String?)? {
        switch target {
        case .meetings:
            return steps.firstIndex { $0.kind == .meetings }.map { ($0, nil) }
        case let .app(name):
            if let index = steps.firstIndex(where: { $0.kind == .app && $0.name == name }) {
                return (index, nil)
            }
            guard others.contains(where: { $0.name == name }),
                  let index = steps.firstIndex(where: { $0.kind == .others })
            else { return nil }
            return (index, name)
        }
    }
}

extension Waterfall {
    /// The bar a click on Weeks lands on. A meeting on a day with no Meetings bar lands on the
    /// app that filled most of its time, inside Others when that is where the app is.
    public func bar(for focus: WaterfallFocus) -> (index: Int, highlight: String?)? {
        if let found = bar(for: focus.target) { return found }
        guard focus.target == .meetings, let clicked = focus.stretch else { return nil }
        var best: (key: String, seconds: TimeInterval)?
        for key in stretches.keys.sorted() {
            let seconds = (stretches[key] ?? []).reduce(0) { total, stretch in
                total + max(0, min(stretch.end, clicked.end).timeIntervalSince(max(stretch.start, clicked.start)))
            }
            if seconds > (best?.seconds ?? 0) { best = (key, seconds) }
        }
        guard let best else { return nil }
        if let index = steps.firstIndex(where: { $0.kind == .app && $0.key == best.key }) { return (index, nil) }
        return steps.firstIndex { $0.kind == .others }.map { ($0, names[best.key]) }
    }
}

extension WeekCalendar.Block {
    /// What clicking the block opens on its day: its app, or for an Others block the app that
    /// filled most of it.
    public var focusTarget: WaterfallFocus.Target? {
        switch category {
        case let .app(name): return .app(name)
        case .others: return apps.first.map { .app($0.name) }
        }
    }
}

extension WeekCalendar {
    /// E6: a legend entry on Weeks. Hovering one, or clicking it to keep it, dims every block
    /// and chip that is not it.
    public enum LegendKey: Sendable, Hashable {
        case category(Category)
        case meeting

        /// Whether a block steps back while this entry has the focus.
        public func dims(_ block: Block) -> Bool { self != .category(block.category) }

        /// Whether a meeting chip steps back while this entry has the focus.
        public var dimsMeetings: Bool { self != .meeting }
    }
}
