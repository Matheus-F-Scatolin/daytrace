import Foundation

/// The README's moving hero (I3): Today's bars rising, one bar opened up, Weeks filling in and
/// one of its blocks opened up, then back to the start.
///
/// SwiftUI animations cannot be recorded from a window that is never on screen, because their
/// ticks follow a display link. So the loop is a fixed timeline instead, and `render-demo` asks it
/// what every frame looks like and draws that frame with animations off. The curves are the
/// app's own: the bars rise on the Today page's timing curve and stagger, and Weeks and the page
/// change settle on `MotionToken.entrance`.
public enum HeroLoop {
    /// Frames per second of the encoded loop.
    public static let framesPerSecond = 25
    /// The whole loop, in seconds.
    public static let duration = 9.2

    public static var frameCount: Int { Int((duration * Double(framesPerSecond)).rounded()) }

    /// Which page a frame shows.
    public enum Scene: Sendable, Equatable {
        case today
        case weeks
    }

    /// What one moment of the loop draws.
    public struct Frame: Sendable, Equatable {
        /// The page on top.
        public var scene: Scene
        /// Seconds since that page started arriving: what the rise and the fill are sampled at.
        public var elapsed: Double
        /// Whether the page's one opened-up bar or block shows its tooltip.
        public var pinned: Bool
        /// While the pages change: how far the new one has come in, 0 to 1. Nil otherwise.
        public var crossfade: Double?
    }

    // The timeline, in seconds from the start of the loop.
    static let todayPinAt = 1.5
    static let toWeeksAt = 3.7
    static let weeksPinAt = 5.4
    static let weeksUnpinAt = 7.8
    static let toTodayAt = 8.7
    /// How long a page change takes to read as finished.
    static let crossfadeSeconds = 0.4

    /// Frame `index` of `frameCount`.
    public static func frame(_ index: Int) -> Frame {
        frame(at: Double(index) / Double(framesPerSecond))
    }

    /// The loop at `t` seconds, wrapped into one turn.
    public static func frame(at t: Double) -> Frame {
        let t = t.truncatingRemainder(dividingBy: duration)
        switch t {
        case ..<todayPinAt:
            return Frame(scene: .today, elapsed: t, pinned: false, crossfade: nil)
        case ..<toWeeksAt:
            return Frame(scene: .today, elapsed: t, pinned: true, crossfade: nil)
        case ..<weeksPinAt:
            let elapsed = t - toWeeksAt
            return Frame(scene: .weeks, elapsed: elapsed, pinned: false, crossfade: change(elapsed))
        case ..<weeksUnpinAt:
            return Frame(scene: .weeks, elapsed: t - toWeeksAt, pinned: true, crossfade: nil)
        case ..<toTodayAt:
            return Frame(scene: .weeks, elapsed: t - toWeeksAt, pinned: false, crossfade: nil)
        default:
            // Back to a flat Today, so the next turn's rise starts where this one ends.
            return Frame(scene: .today, elapsed: 0, pinned: false, crossfade: change(t - toTodayAt))
        }
    }

    /// The page change's progress `elapsed` seconds in, or nil once it has settled.
    private static func change(_ elapsed: Double) -> Double? {
        elapsed < crossfadeSeconds ? entrance(elapsed) : nil
    }

    // MARK: Curves

    /// How far bar `index` of the waterfall has risen, 0 to 1: the Today page's own
    /// `timingCurve(0.2, 0.7, 0.2, 1)` over 0.5 s, each bar 90 ms after the one before.
    public static func barRise(index: Int, elapsed: Double) -> Double {
        riseCurve.value(at: (elapsed - Double(index) * 0.09) / 0.5)
    }

    /// How far a block on the Weeks grid has filled in, 0 to 1: column by column, 90 ms apart,
    /// and 30 ms between the blocks of one column, each settling on `MotionToken.entrance`.
    public static func blockFill(column: Int, block: Int, elapsed: Double) -> Double {
        entrance(elapsed - Double(column) * 0.09 - Double(block) * 0.03)
    }

    /// `MotionToken.entrance`, a critically damped spring, `t` seconds in.
    public static func entrance(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard case let .spring(response, _) = MotionToken.entrance.curve else { return 1 }
        let omega = 2 * Double.pi / response
        return min(1, 1 - (1 + omega * t) * exp(-omega * t))
    }

    static let riseCurve = CubicBezier(x1: 0.2, y1: 0.7, x2: 0.2, y2: 1)

    // MARK: What opens up

    /// The block the Weeks frames open up: the longest on `day`, the earliest of equals.
    public static func pinnedBlock(in week: WeekCalendar.Week, day: String) -> WeekCalendar.Block? {
        guard let column = week.days.first(where: { $0.day == day }) else { return nil }
        return column.blocks.min { a, b in
            a.minutes != b.minutes ? a.minutes > b.minutes : a.start < b.start
        }
    }
}

/// A CSS-style `cubic-bezier(x1, y1, x2, y2)` from (0, 0) to (1, 1), the curve SwiftUI's
/// `timingCurve` draws.
public struct CubicBezier: Sendable, Equatable {
    public var x1, y1, x2, y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// The curve's height where its x is `progress`, clamped to 0...1 outside it.
    public func value(at progress: Double) -> Double {
        guard progress > 0 else { return 0 }
        guard progress < 1 else { return 1 }
        // Solve x(s) = progress for the curve parameter s by bisection: x is monotonic for
        // control points inside 0...1, and forty halvings is far below a pixel.
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if Self.coordinate(mid, x1, x2) < progress { low = mid } else { high = mid }
        }
        return Self.coordinate((low + high) / 2, y1, y2)
    }

    private static func coordinate(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        let r = 1 - s
        return 3 * r * r * s * p1 + 3 * r * s * s * p2 + s * s * s
    }
}
