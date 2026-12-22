import SwiftUI
import WorklensCore

/// E4: under Today's chart, how many screenshots are still waiting for a summary; when something
/// is in the way, what it is and a link to the Settings section that fixes it. On today, the
/// screenshots the budget put on hold have a line of their own. Its dot stays still: the page is
/// already whole above it. `ReaderWaiting.showsUnderChart` says when it is worth drawing, and
/// `TodayPage` fades it in and out without moving anything.
struct ReaderWaitingLine: View {
    let waiting: ReaderWaiting
    let open: (SettingsSection) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            if let line = waiting.waitingLine {
                HStack(spacing: 7) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: ReaderWaitingPulse.size, height: ReaderWaitingPulse.size)
                        .accessibilityHidden(true)
                    ReaderWaitingCount(line: line, count: waiting.pending, emphasis: false)
                }
                .accessibilityElement(children: .combine)
                if let cause = waiting.cause {
                    ReaderWaitingCause(cause: cause, open: open)
                }
            }
            if let hold = waiting.onHoldLine {
                HStack(spacing: 7) {
                    Circle()
                        .fill(ReaderTheme.faint)
                        .frame(width: ReaderWaitingPulse.size, height: ReaderWaitingPulse.size)
                        .accessibilityHidden(true)
                    ReaderWaitingCount(line: hold, count: waiting.onHold, emphasis: false)
                    // The budget's own cause already links to Usage when it is why screenshots
                    // wait; a second link to the same place on the next line is noise.
                    if waiting.cause?.link != .usage {
                        Button(ReaderWaiting.Link.usage.label) { open(.usage) }
                            .buttonStyle(.settingsLink)
                    }
                }
            }
        }
        .font(ReaderTheme.Size.chip)
        .foregroundStyle(ReaderTheme.muted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: waiting.cause)
    }

    private var dotColor: Color {
        waiting.cause?.isProblem == true ? ReaderTheme.warn : ReaderTheme.accent
    }
}

/// E4: a page with nothing drawn yet because nothing is summarized: the count stands where
/// "Nothing recorded on this day yet." stood, and under it the cause, or that the day fills in.
struct ReaderWaitingEmpty: View {
    let waiting: ReaderWaiting
    let open: (SettingsSection) -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let line = waiting.waitingLine {
                HStack(spacing: 7) {
                    ReaderWaitingPulse(
                        color: waiting.cause?.isProblem == true ? ReaderTheme.warn : ReaderTheme.accent
                    )
                    ReaderWaitingCount(line: line, count: waiting.pending, emphasis: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let cause = waiting.cause {
                ReaderWaitingCause(cause: cause, open: open)
                    .font(.callout)
            } else {
                Text(ReaderWaiting.fillsIn)
                    .font(.callout)
            }
            if let hold = waiting.onHoldLine {
                Text(hold).font(.callout)
            }
        }
        .foregroundStyle(ReaderTheme.muted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: Theme.ReaderWindow.cardWidth)
    }
}

/// The count, with its figure in the text colour and rolling as it changes.
private struct ReaderWaitingCount: View {
    let line: String
    let count: Int
    /// The empty page's title: the whole line in the text colour, medium.
    let emphasis: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(attributed)
            .monospacedDigit()
            .foregroundStyle(emphasis ? ReaderTheme.text : ReaderTheme.muted)
            .fontWeight(emphasis ? .medium : nil)
            .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
            .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: count)
    }

    /// The figure, set apart from the words around it, in whichever order the language puts them.
    private var attributed: AttributedString {
        var text = AttributedString(line)
        if let range = text.range(of: String(count)) {
            text[range].foregroundColor = ReaderTheme.text
            text[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

/// The sentence that names what is in the way, and its link.
private struct ReaderWaitingCause: View {
    let cause: ReaderWaiting.Cause
    let open: (SettingsSection) -> Void

    var body: some View {
        VStack(spacing: 2) {
            Text(cause.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 520)
            Button(cause.link.label) { open(cause.link.section) }
                .buttonStyle(.settingsLink)
        }
        .transition(.opacity)
    }
}

/// A 7 pt dot whose ring swells and fades every 1.6 s: still waiting, still moving. Held still
/// under Reduce Motion, where the dot alone says it.
struct ReaderWaitingPulse: View {
    static let size: CGFloat = 7
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swelling = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: Self.size, height: Self.size)
            .background {
                if !reduceMotion {
                    Circle()
                        .fill(color.opacity(0.55))
                        .scaleEffect(swelling ? 3 : 1)
                        .opacity(swelling ? 0 : 1)
                }
            }
            .onAppear { startPulse() }
            .onChange(of: reduceMotion) { _, _ in startPulse() }
            .accessibilityHidden(true)
    }

    private func startPulse() {
        swelling = false
        guard !reduceMotion else { return }
        // The one ambient motion on the page, like the tour's pulse: a named exception to the
        // tokens, because a token is a change of state and this is a state holding.
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { swelling = true }
    }
}
