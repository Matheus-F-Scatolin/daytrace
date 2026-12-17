import SwiftUI
import WorklensCore

/// One frame of the README's hero loop (I3), handed to the Today and Weeks pages by
/// `render-demo`. Nil everywhere else, so in the app the pages animate and open their tooltips
/// exactly as they always do.
///
/// The frames have to be stepped rather than recorded: a window that is never on screen gets no
/// display-link ticks, so a live SwiftUI animation there does not advance. With a frame set, the
/// waterfall's bars and the week's blocks take their height and opacity from `HeroLoop` at
/// `elapsed`, and the pinned bar or block shows its tooltip.
struct DemoFrame: Equatable {
    /// Seconds since the page started arriving, which is what the rise and the fill sample.
    var elapsed: Double
    /// The waterfall bar whose tooltip is open.
    var pinnedBar: Int?
    /// The Weeks block whose tooltip is open: its day and its `WeekCalendar.Block.id`.
    var pinnedBlock: (day: String, block: String)?

    static func == (lhs: DemoFrame, rhs: DemoFrame) -> Bool {
        lhs.elapsed == rhs.elapsed && lhs.pinnedBar == rhs.pinnedBar
            && lhs.pinnedBlock?.day == rhs.pinnedBlock?.day && lhs.pinnedBlock?.block == rhs.pinnedBlock?.block
    }
}

private struct DemoFrameKey: EnvironmentKey {
    static let defaultValue: DemoFrame? = nil
}

extension EnvironmentValues {
    /// Set only by `render-demo`; see `DemoFrame`.
    var demoFrame: DemoFrame? {
        get { self[DemoFrameKey.self] }
        set { self[DemoFrameKey.self] = newValue }
    }
}

/// A Weeks block or meeting chip arriving: fading in and growing from 40 % of its height.
struct DemoFill: ViewModifier {
    let progress: Double?

    func body(content: Content) -> some View {
        if let progress {
            content
                .opacity(progress)
                .scaleEffect(x: 1, y: 0.4 + 0.6 * progress, anchor: .top)
        } else {
            content
        }
    }
}
