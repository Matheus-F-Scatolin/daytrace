import SwiftUI
import WorklensCore

/// E8: the lens at the top of the rail, live. It breathes while Daytrace captures, turns grey
/// with a caption when paused, and a click is the switch: it pauses until you resume, and a
/// second click resumes. The caption under it says which; timed pauses and Capture now stay in
/// the menu-bar menu.
///
/// Pausing and resuming is a calm crossfade, as the owner asked in round 2: the ring's colour
/// eases to grey, the dot fades out as two pause bars fade in, and the caption fades in
/// beneath, in a slot the rail keeps for it. Nothing scales, wobbles or flashes; under Reduce Motion the dot holds still and
/// every change is the short crossfade.
struct ReaderLensControl: View {
    @ObservedObject var model: AppModel
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One line of `.caption2`, kept whether or not there is a caption.
    static let captionHeight: CGFloat = 14

    var body: some View {
        // Read again every half minute, so a timed pause ends here on its own.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let lens = ReaderLens.of(model.state.scheduler, now: context.date)
            let click = ReaderLens.click(model.menu.captureRow, model.state.scheduler)
            VStack(spacing: 2) {
                Button(action: toggle) {
                    ReaderLensMark(lens: lens)
                        .frame(width: 34, height: 34)
                        .background {
                            RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem)
                                .fill(ReaderTheme.active.opacity(hovered ? 0.7 : 0))
                                .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(ReaderPressStyle(scale: MotionToken.railPressScale))
                .onHover { hovered = $0 }
                // The rail's own label, saying what a click does. VoiceOver reads the whole state,
                // until when included, with the click as its hint; the caption is one word of it.
                .readerRailLabel(click.title, hint: click.until, shown: hovered, inset: 2)
                .accessibilityLabel(model.menu.iconLabel)
                .accessibilityHint(click.title)
                .accessibilityAddTraits(.isButton)
                // One short line ("Paused", "Stopped") in a slot that is there in every state, so
                // the rail's icons never move. "Paused / until you resume" wrapped to three lines
                // in the rail and pushed every icon under it down.
                Text(lens.caption.first ?? "")
                    .font(.caption2)
                    .foregroundStyle(ReaderTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: ReaderRail.width - 8, height: Self.captionHeight)
                    .opacity(lens.caption.isEmpty ? 0 : 1)
                    .accessibilityHidden(true)
                    // The caption fades in beneath the ring, a beat after the ring turns.
                    .animation(
                        reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.22).delay(0.09),
                        value: lens.caption
                    )
            }
        }
    }

    /// Capturing pauses until you resume; paused or stopped starts again, as the menu's first
    /// capture row would.
    private func toggle() {
        switch model.menu.captureRow {
        case .pause: model.pause(.untilResumed)
        case .resume, .start: model.startOrResume()
        }
    }
}

/// The ring, the breathing dot and the pause bars, drawn in one 15 pt frame so a state change is
/// three fades in place.
struct ReaderLensMark: View {
    let lens: ReaderLens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(lens.isLive ? ReaderTheme.accent : ReaderTheme.faint, lineWidth: 2.2)
                .frame(width: 15, height: 15)
                .animation(fade(0.32), value: lens.isLive)
            breath {
                Circle().fill(ReaderTheme.accent).frame(width: 5.2, height: 5.2)
            }
            .opacity(lens.isLive ? 1 : 0)
            .animation(fade(0.24), value: lens.isLive)
            HStack(spacing: 1.3) {
                Capsule().frame(width: 1.8, height: 5.2)
                Capsule().frame(width: 1.8, height: 5.2)
            }
            .foregroundStyle(ReaderTheme.faint)
            .opacity(lens.mode == .paused ? 1 : 0)
            // The bars come in a beat after the dot starts to go, so the two never sit on top
            // of each other at full strength.
            .animation(lens.mode == .paused ? fade(0.24).delay(0.08) : fade(0.24), value: lens.mode)
        }
        .accessibilityHidden(true)
    }

    private func fade(_ duration: Double) -> Animation {
        reduceMotion ? Theme.Motion.crossfade : .easeInOut(duration: duration)
    }

    /// Capturing: the dot's opacity goes 1 → 0.55 → 1 over 2.4 s, again and again. Held still
    /// under Reduce Motion and in every other state. The one ambient motion on the rail, a named
    /// exception to the tokens like the tour's pulse: a token is a change, this is a state.
    @ViewBuilder
    private func breath<Dot: View>(@ViewBuilder _ dot: () -> Dot) -> some View {
        if lens.mode == .capturing && !reduceMotion {
            dot().phaseAnimator([1.0, 0.55]) { content, opacity in
                content.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 1.2)
            }
        } else {
            dot()
        }
    }
}
