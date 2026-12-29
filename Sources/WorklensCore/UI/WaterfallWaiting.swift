import Foundation

/// The time Daytrace recorded while nothing could summarize it, on the Today chart. Without it a
/// plan at its limit reads as an afternoon away from the Mac: the screenshots are saved, and no
/// app has their minutes until they are summarized.
///
/// It is the chart's alone. `DailyStats`, Weeks and the MCP server count described time, and the
/// minutes move into their apps there and here when the summaries catch up.
extension Waterfall {
    /// A saved screenshot with no summary yet.
    public struct WaitingFrame: Sendable, Equatable {
        public var at: Date
        /// The seconds it stands for, as it was captured.
        public var interval: TimeInterval

        public init(at: Date, interval: TimeInterval) {
            self.at = at
            self.interval = interval
        }
    }

    /// Frames closer than three of their own ticks are one stretch, as on the timeline
    /// (`TimelineWriter.gapTolerance`), and the last one stands for one tick, never past `now`.
    public static func waitingStretches(of frames: [WaitingFrame], now: Date) -> [Stretch] {
        var stretches: [Stretch] = []
        var previous: WaitingFrame?
        for frame in frames.sorted(by: { $0.at < $1.at }) {
            let end = max(frame.at, min(now, frame.at.addingTimeInterval(frame.interval)))
            if let previous,
               frame.at.timeIntervalSince(previous.at)
                <= max(max(previous.interval, frame.interval) * 3, TimelineWriter.minimumGapTolerance) {
                stretches[stretches.count - 1].end = max(stretches[stretches.count - 1].end, end)
            } else {
                stretches.append(Stretch(start: frame.at, end: end))
            }
            previous = frame
        }
        return stretches.filter { $0.end > $0.start }
    }

    /// This chart with a Waiting bar before Total, and its minutes in the day's active time.
    /// Time an app or a meeting already has is not counted again. The chart unchanged when what
    /// is left is under `meetingsFloor` minutes.
    ///
    /// - Parameter back: when summaries return, nil when nobody knows.
    public func adding(
        waiting frames: [WaitingFrame], back: Date?, now: Date,
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> Waterfall {
        let covered = Waterfall.union(stretches.values.flatMap { $0 } + meetings)
        let left = Waterfall.waitingStretches(of: frames, now: now)
            .flatMap { Waterfall.subtract(covered, from: $0) }
        let minutes = StatsAggregator.minutes(left.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) })
        guard minutes >= Waterfall.meetingsFloor, var total = steps.last, total.kind == .total else { return self }
        var chart = self
        let step = Step(
            kind: .waiting, name: ReaderShellCopy.waiting, from: activeMinutes, to: activeMinutes + minutes,
            key: WaterfallDetail.waitingKey)
        total.to = step.to
        chart.steps = steps.dropLast() + [step, total]
        chart.activeMinutes = step.to
        let text = ReaderShellCopy.waitingMoment(back: back, now: now, timeZone: timeZone, locale: locale)
        chart.waiting = left.map { Stretch(start: $0.start, end: $0.end, text: text) }
        chart.names[WaterfallDetail.waitingKey] = step.name
        let first = left.map(\.start).min() ?? now
        let last = left.map(\.end).max() ?? now
        chart.waitingMeaning = L10n.format(
            "%1$@ to %2$@.", clock(first, timeZone: timeZone, locale: locale),
            clock(last, timeZone: timeZone, locale: locale)
        ) + " " + ReaderShellCopy.waitingMeaning(back: back, now: now, timeZone: timeZone, locale: locale)
        return chart
    }
}
