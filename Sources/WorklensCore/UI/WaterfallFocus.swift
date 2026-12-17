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

    public init(day: String, target: Target) {
        self.day = day
        self.target = target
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
