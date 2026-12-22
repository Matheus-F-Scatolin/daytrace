import Foundation

/// What Settings → Usage's "Your Claude plan" card shows (C1): one meter per plan window, with
/// its percentage, when it resets, and the tick where Daytrace leaves the rest of the plan to you
/// (`SUBSCRIPTION_HEADROOM_PERCENT`).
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
        /// `34%`, or `No reading` when stale.
        public var value: String
        /// `Resets at 15:40`, `Resets Thursday 09:00`, or the stale sentence.
        public var resetLine: String
        /// `Daytrace is leaving the rest to you`, after the reset line, for a window at the tick.
        public var note: String?
        public var stale: Bool
        /// At the pause tick or past it, while the tick means something (below 100%).
        public var atThreshold: Bool
    }

    public var windows: [Window]
    /// Where the pause tick sits, 0…1, or nil at 100%, where nothing is held back.
    public var threshold: Double?
    /// `Counts all your Claude use, not only Daytrace's. As of 14:02.`
    public var footnote: String

    /// - Parameter sayWhy: adds "Daytrace is leaving the rest to you" to a window at the tick.
    ///   Off when a status strip on the card already says it (C6).
    public static func claude(
        _ reading: ClaudePlanReading?, thresholdPercent: Int, sayWhy: Bool = true, now: Date,
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> PlanMeter? {
        guard let reading, !reading.windows.isEmpty else { return nil }
        let percent = min(max(thresholdPercent, PlanHeadroom.percentRange.lowerBound), PlanHeadroom.percentRange.upperBound)
        let threshold: Double? = percent < 100 ? Double(percent) / 100 : nil
        let windows = reading.windows.map { window -> Window in
            let label = label(window.name)
            let stale = window.resetsAt.map { $0 <= now } ?? false
            if stale, let resetsAt = window.resetsAt {
                return Window(
                    id: window.name, label: label, fraction: 0, value: L10n.string("No reading"),
                    resetLine: resetLine(resetsAt, past: true, now: now, timeZone: timeZone, locale: locale),
                    note: nil, stale: true, atThreshold: false
                )
            }
            let fraction = min(max(window.utilization, 0), 1)
            let rounded = Int((fraction * 100).rounded())
            // A cap on one model never pauses Daytrace (`PlanHeadroom`), so its bar has no tick.
            let atThreshold = ClaudePlanReading.isModelWindow(window.name)
                ? false : threshold.map { window.utilization >= $0 - 1e-9 } ?? false
            let line = window.resetsAt.map {
                resetLine($0, past: false, now: now, timeZone: timeZone, locale: locale)
            } ?? ""
            return Window(
                id: window.name, label: label, fraction: fraction, value: Format.percent(rounded, locale: locale),
                resetLine: line, note: atThreshold && sayWhy ? L10n.string("Daytrace is leaving the rest to you") : nil,
                stale: false, atThreshold: atThreshold
            )
        }
        let footnote = L10n.format(
            "Counts all your Claude use, not only Daytrace's. As of %@.",
            Format.clockOrDay(reading.observedAt, now: now, timeZone: timeZone, locale: locale)
        )
        return PlanMeter(windows: windows, threshold: threshold, footnote: footnote)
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

/// C5: the handle above the Claude plan's windows that sets `SUBSCRIPTION_HEADROOM_PERCENT`, the
/// share of either window Daytrace uses before it leaves the rest to you. It snaps to the same
/// stops Settings → Advanced offers.
public enum PlanThreshold {
    /// Where the handle can rest, left to right.
    public static let stops = [50, 60, 70, 80, 90, 100]

    /// The stop nearest `percent`, a position along the whole meter (0 at its left end, 100 at
    /// its right); anything left of the first stop is the first stop.
    public static func snap(_ percent: Double) -> Int {
        guard percent.isFinite else { return PlanHeadroom.defaultPercent }
        let lowest = Double(stops.first ?? 50), highest = Double(stops.last ?? 100)
        let clamped = min(max(percent, lowest), highest)
        return stops.min { abs(Double($0) - clamped) < abs(Double($1) - clamped) } ?? PlanHeadroom.defaultPercent
    }

    /// What a press on the handle's strip does (UX 60).
    public enum Press: Sendable, Equatable {
        /// The knob is held, this many points from its centre, so it never jumps to the pointer.
        case grab(offset: Double)
        /// A stop's tick or number: the knob glides there.
        case go(Int)
        /// An empty part of the strip.
        case nothing
    }

    /// How close to the knob's centre a press takes hold of it, and how close to a stop, across,
    /// it counts as one on that stop.
    public static let reach = 14.0

    /// How far the knob reaches from its centre.
    public static let knobRadius = 8.0

    /// Where the knob, and a stop's tick, stands for a percentage: along the meter, except that at
    /// its end the whole knob stays on the track.
    public static func position(_ percent: Double, width: Double) -> Double {
        min(width * percent / 100, max(0, width - knobRadius))
    }

    /// The left edge of words centred on `center`, kept inside a track `width` wide.
    public static func labelStart(center: Double, labelWidth: Double, width: Double) -> Double {
        max(0, min(center - labelWidth / 2, width - labelWidth))
    }

    /// Whether a press here takes hold of the knob. `x` and `y` are in the strip; `knobY` is the
    /// knob's centre.
    public static func holdsKnob(x: Double, y: Double, width: Double, value: Int, knobY: Double) -> Bool {
        hypot(x - position(Double(value), width: width), y - knobY) <= reach
    }

    /// The knob first; then a stop, from `stopsY` (the top of the ticks) down; then nothing.
    public static func press(
        x: Double, y: Double, width: Double, value: Int, knobY: Double, stopsY: Double
    ) -> Press {
        guard width > 0 else { return .nothing }
        if holdsKnob(x: x, y: y, width: width, value: value, knobY: knobY) {
            return .grab(offset: x - position(Double(value), width: width))
        }
        guard y >= stopsY,
              let stop = stops.min(by: {
                  abs(position(Double($0), width: width) - x) < abs(position(Double($1), width: width) - x)
              }),
              stop != value, abs(position(Double(stop), width: width) - x) <= reach else { return .nothing }
        return .go(stop)
    }

    /// Where a held knob is, in percent, with the pointer at `x`. Nil until it has moved: a click on
    /// the knob changes nothing, even with a value the file set between two stops.
    public static func held(x: Double, offset: Double, width: Double, moved: Bool) -> Double? {
        guard moved, width > 0 else { return nil }
        return min(max((x - offset) / width * 100, Double(stops.first ?? 50)), Double(stops.last ?? 100))
    }

    /// The stop `steps` away from `current`, for the arrow keys and VoiceOver: a value the file set
    /// between two stops moves to the next one in that direction. Stays put at either end.
    public static func step(from current: Int, by steps: Int) -> Int {
        guard steps != 0 else { return current }
        if steps > 0 {
            let above = stops.filter { $0 > current }
            return above.isEmpty ? (stops.last ?? current) : above[min(steps, above.count) - 1]
        }
        let below = Array(stops.filter { $0 < current }.reversed())
        return below.isEmpty ? (stops.first ?? current) : below[min(-steps, below.count) - 1]
    }

    /// `Up to 80%`, on the handle.
    public static func handleLabel(_ percent: Int, locale: Locale = Format.fixed) -> String {
        L10n.format("Up to %@", Format.percent(percent, locale: locale))
    }

    /// The sentence under the windows: how much of each window Daytrace uses, and what is left. It
    /// names the two that count, since the card may also show a cap on one model, which never does.
    public static func caption(_ percent: Int, locale: Locale = Format.fixed) -> String {
        guard percent < 100 else {
            return L10n.string("Daytrace uses the 5-hour window and this week's until your plan says one is at its limit.")
        }
        return L10n.format(
            "Daytrace uses the 5-hour window and this week's up to %@; the other %@ of each is left for your own work.",
            Format.percent(percent, locale: locale), Format.percent(100 - percent, locale: locale))
    }
}
