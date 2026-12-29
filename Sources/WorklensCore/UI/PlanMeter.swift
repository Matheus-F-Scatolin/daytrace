import Foundation

/// What Settings → Usage's "Your Claude plan" card shows (C1): one meter per plan window, with
/// its percentage, when it resets, and where Daytrace stops in it (`PlanStops`).
///
/// The windows count all of your Claude use, so the card never shows a Daytrace share. A window
/// past its reset time is a stale reading: your use since the reset is unknown, so it says so
/// rather than showing 0%.
public struct PlanMeter: Equatable, Sendable {
    public struct Window: Equatable, Sendable, Identifiable {
        public var id: String
        public var label: String
        /// 0…1, for the bar. Zero when stale.
        public var fraction: Double
        /// `34% used`, or `No reading` when stale.
        public var value: String
        /// `Resets at 15:40`, `Resets Thursday 09:00`, or the stale sentence.
        public var resetLine: String
        /// What happens at the stop: `Past 80%, summaries wait until then`. After the reset line.
        public var stopLine: String?
        public var stale: Bool
        /// At its stop or past it, so Daytrace is not using the plan.
        public var atStop: Bool
        /// Where Daytrace stops in this window; nil for a cap on one model, which never stops it.
        public var stop: PlanStop?

        /// Which of the two stops this window's bar sets; nil for a window without one of its own.
        public var setting: PlanWindow? { PlanWindow(rawValue: id) }
        /// The stop along the bar, 0…1; nil at its end, where no part of the bar is left out.
        public var threshold: Double? {
            stop.flatMap { $0.percent < 100 ? Double($0.percent) / 100 : nil }
        }
        /// `Resets at 15:40. Past 80%, summaries wait until then.`
        public var line: String {
            guard let stopLine, !resetLine.isEmpty else { return resetLine }
            return "\(resetLine). \(stopLine)"
        }
    }

    public var windows: [Window]
    /// `Counts all your Claude use, not only Daytrace's. As of 14:02.`
    public var footnote: String

    /// - Parameter model: the Claude model that summarizes (`sonnet`). A cap on any other model says
    ///   nothing about your summaries, so it is left out.
    /// - Parameter next: the way to summarize that takes over at a stop; nil when there is none
    ///   and the screenshots wait.
    /// - Parameter sayWhy: says what is happening on a window at its stop. Off when a status
    ///   strip on the card already says it (C6).
    public static func claude(
        _ reading: ClaudePlanReading?, model: String? = nil, stops: PlanStops, next: SummaryProvider? = nil,
        sayWhy: Bool = true, now: Date,
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> PlanMeter? {
        guard let reading else { return nil }
        let shown = reading.windows(for: model)
        guard !shown.isEmpty else { return nil }
        let windows = shown.map { window -> Window in
            let label = label(window.name)
            let stop = stops.stop(for: window.name)
            let stale = window.resetsAt.map { $0 <= now } ?? false
            if stale, let resetsAt = window.resetsAt {
                return Window(
                    id: window.name, label: label, fraction: 0, value: L10n.string("No reading"),
                    resetLine: resetLine(resetsAt, past: true, now: now, timeZone: timeZone, locale: locale),
                    stopLine: nil, stale: true, atStop: false, stop: stop
                )
            }
            let fraction = min(max(window.utilization, 0), 1)
            let rounded = Int((fraction * 100).rounded())
            let atStop = stop?.isReached(by: window.utilization) ?? false
            let line = window.resetsAt.map {
                resetLine($0, past: false, now: now, timeZone: timeZone, locale: locale)
            } ?? ""
            return Window(
                id: window.name, label: label, fraction: fraction,
                value: L10n.format("%@ used", Format.percent(rounded, locale: locale)),
                resetLine: line,
                stopLine: atStop && !sayWhy ? nil : stop.map { stopLine($0, reached: atStop, next: next, locale: locale) },
                stale: false, atStop: atStop, stop: stop
            )
        }
        let footnote = L10n.format(
            "Counts all your Claude use, not only Daytrace's. As of %@.",
            Format.clockOrDay(reading.observedAt, now: now, timeZone: timeZone, locale: locale)
        )
        return PlanMeter(windows: windows, footnote: footnote)
    }

    /// `5-hour window`, `This week`, and a plain name for a window not seen when this was built.
    public static func label(_ name: String) -> String {
        switch name {
        case "five_hour": L10n.string("5-hour window")
        case "seven_day": L10n.string("This week")
        default:
            if let model = ClaudePlanReading.model(ofWindow: name) {
                L10n.format("This week, %@", model)
            } else {
                L10n.string("Another limit")
            }
        }
    }

    /// What happens at the stop, after the sentence that says when the window resets.
    static func stopLine(_ stop: PlanStop, reached: Bool, next: SummaryProvider?, locale: Locale) -> String {
        guard case let .at(percent) = stop else { return L10n.string("Daytrace never stops by itself.") }
        let name = next.map(SummaryConnection.name)
        if reached {
            return name.map { L10n.format("%@ summarizes until then.", $0) } ?? L10n.string("Summaries wait until then.")
        }
        let share = Format.percent(percent, locale: locale)
        // Nothing is past 100%, so the last stop is said to be at it.
        if percent >= 100 {
            return name.map { L10n.format("At %1$@, %2$@ summarizes until then.", share, $0) }
                ?? L10n.format("At %@, summaries wait until then.", share)
        }
        return name.map { L10n.format("Past %1$@, %2$@ summarizes until then.", share, $0) }
            ?? L10n.format("Past %@, summaries wait until then.", share)
    }

    /// One reset wording, the clock: `Resets at 15:40` today, `Resets Thursday 09:00` later on;
    /// `Reset at 15:40; the next summary brings a new reading` once it has passed.
    static func resetLine(
        _ resetsAt: Date, past: Bool, now: Date, timeZone: TimeZone, locale: Locale
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.isDate(resetsAt, inSameDayAs: now)
        let when = Format.clockOrDay(resetsAt, now: now, timeZone: timeZone, locale: locale)
        switch (past, today) {
        case (false, true): return L10n.format("Resets at %@", when)
        case (false, false): return L10n.format("Resets %@", when)
        case (true, true): return L10n.format("Reset at %@; the next summary brings a new reading", when)
        case (true, false): return L10n.format("Reset %@; the next summary brings a new reading", when)
        }
    }

    /// The sentence pinned to the top of the plan card (C6) while Daytrace leaves the plan to you
    /// or the plan is at its limit: the same words Settings → Connections puts on Claude's row
    /// (`SummaryNotices.rowProblem`), so the two never disagree.
    public struct Strip: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Daytrace is leaving the rest of the plan to you: soft terracotta.
            case headroom
            /// The plan said it is at its limit: warn.
            case limit
        }

        public var text: String
        public var kind: Kind
        public var help: HelpLink
    }

    /// The strip for a row problem, or nil for one that is not about the plan's fill (a sign-in,
    /// a slow call): those stay on the Connections row, where the fix is.
    public static func strip(_ problem: (text: String, help: HelpLink?)?) -> Strip? {
        guard let problem, let help = problem.help else { return nil }
        switch help {
        case .planHeadroom: return Strip(text: problem.text, kind: .headroom, help: help)
        case .planLimit: return Strip(text: problem.text, kind: .limit, help: help)
        default: return nil
        }
    }

    // MARK: ChatGPT (C7)

    /// The info mark's tooltip on ChatGPT's card: `codex exec` reports tokens per turn and no plan
    /// windows, so there is no meter to draw, and no percentage is estimated.
    public static var codexNotShared: String {
        L10n.string("ChatGPT doesn't share how full your plan is")
    }

    /// `At its limit; Daytrace tries again in 15 minutes.` while the chain is skipping ChatGPT
    /// for its limit, nil otherwise. ChatGPT names no reset time, so the wait is the chain's own
    /// quarter hour (`DescriberChain.skipFor`), counted down.
    public static func codexLimitLine(
        skips: [SummaryNotices.Skip], now: Date, timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String? {
        guard let skip = skips.first(where: { $0.provider == .codex }), skip.until > now,
              case let .usageLimit(resetsAt) = skip.kind else { return nil }
        if resetsAt != nil {
            return L10n.format(
                "At its limit; Daytrace tries again at %@.",
                Format.clockOrDay(skip.until, now: now, timeZone: timeZone, locale: locale))
        }
        let minutes = max(1, Int((skip.until.timeIntervalSince(now) / 60).rounded(.up)))
        return L10n.plural(
            count: minutes,
            one: "At its limit; Daytrace tries again in %lld minute.",
            other: "At its limit; Daytrace tries again in %lld minutes.")
    }

    /// Said when Claude is in the order but no call has reported the plan yet.
    public static var noReading: String {
        L10n.string("The next summary through your Claude plan shows how full it is.")
    }
}

/// The round handle on each of the Claude plan's bars, which sets where Daytrace stops in that
/// window (`PlanStops`). It snaps to the same stops Settings → Advanced offers.
public enum PlanThreshold {
    /// Where the handle can rest, left to right. At the last one it also switches between stopping
    /// at 100% and no stop at all.
    public static let stops = [50, 60, 70, 80, 90, 100]

    /// The stop nearest `percent`, a position along the whole bar (0 at its left end, 100 at its
    /// right); anything left of the first stop is the first stop.
    public static func snap(_ percent: Double) -> Int {
        guard percent.isFinite else { return PlanStop.standard.percent }
        return stops.min { abs(Double($0) - percent) < abs(Double($1) - percent) } ?? PlanStop.standard.percent
    }

    /// How close to the handle's centre a press takes hold of it.
    public static let reach = 14.0

    /// How far the handle reaches from its centre.
    public static let knobRadius = 8.0

    /// Where the handle stands for a percentage: along the bar, except that at its end the whole
    /// handle stays on it.
    public static func position(_ percent: Double, width: Double) -> Double {
        min(width * percent / 100, max(0, width - knobRadius))
    }

    /// The stop `steps` away from `current`, for the arrow keys and VoiceOver, with no stop as the
    /// one after 100%: a value the file set between two stops moves to the next one in that
    /// direction. Stays put at either end.
    public static func step(from current: PlanStop, by steps: Int) -> PlanStop {
        let ladder = stops.map(PlanStop.at) + [.never]
        func rank(_ stop: PlanStop) -> Int { stop == .never ? 101 : stop.percent }
        guard steps != 0 else { return current }
        if steps > 0 {
            let above = ladder.filter { rank($0) > rank(current) }
            return above.isEmpty ? .never : above[min(steps, above.count) - 1]
        }
        let below = Array(ladder.filter { rank($0) < rank(current) }.reversed())
        return below.isEmpty ? ladder[0] : below[min(-steps, below.count) - 1]
    }

    /// Between stopping here and no stop; nothing anywhere else on the bar.
    public static func toggled(_ stop: PlanStop) -> PlanStop {
        switch stop {
        case .never: .at(100)
        case .at(100): .never
        case .at: stop
        }
    }

    /// `Stops at 80%`, at the right of the bar's title.
    public static func label(_ stop: PlanStop, locale: Locale = Format.fixed) -> String {
        guard case let .at(percent) = stop else { return L10n.string("No stop") }
        return L10n.format("Stops at %@", Format.percent(percent, locale: locale))
    }
}

/// One press on a plan bar, from where it lands until it is let go.
///
/// On the handle, it holds it by the point it was taken, so the handle never jumps; let go without
/// having moved, it changes nothing, except at the bar's end, where it switches between stopping
/// at 100% and no stop. Anywhere else on the bar, the handle comes to the nearest stop and is held
/// from there.
public struct PlanHandlePress: Equatable, Sendable {
    /// How far the pointer goes before a press is a drag and no longer a click.
    static let slack = 3.0

    /// The stop the press began on.
    public let start: PlanStop
    /// Where the handle is now.
    public private(set) var stop: PlanStop
    private let startX: Double
    private let offset: Double
    private let onHandle: Bool
    private var moved = false

    public init(x: Double, width: Double, stop: PlanStop) {
        start = stop
        startX = x
        let centre = PlanThreshold.position(Double(stop.percent), width: width)
        onHandle = abs(x - centre) <= PlanThreshold.reach
        offset = onHandle ? x - centre : 0
        self.stop = stop
        if !onHandle { snap(x, width: width) }
    }

    public mutating func move(x: Double, width: Double) {
        guard moved || abs(x - startX) >= Self.slack else { return }
        moved = true
        snap(x - offset, width: width)
    }

    /// The stop to keep once the press is let go.
    public var released: PlanStop { onHandle && !moved ? PlanThreshold.toggled(stop) : stop }

    /// Arriving at the end is a stop at 100%; staying there keeps whichever of the two it was.
    private mutating func snap(_ x: Double, width: Double) {
        guard width > 0 else { return }
        let percent = PlanThreshold.snap(x / width * 100)
        if percent != stop.percent { stop = .at(percent) }
    }
}
