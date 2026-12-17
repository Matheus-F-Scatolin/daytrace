import SwiftUI
import WorklensCore

/// Your own Today between finishing the welcome and your first summary (G4, I7): what is
/// happening, with a breathing dot and no number, the two steps it depends on, and the way back
/// to the sample week. It gives way to the first bar on its own: the model reads the index again
/// the moment the first summary lands (`AppModel.sampleWeekSummaryArrived`).
///
/// When something is in the way (Screen Recording, no way to summarize, paused, stopped), the
/// line says that instead, in the menu's words, and the dot stops breathing.
struct FirstSummaryWaitingPage: View {
    @ObservedObject var model: AppModel
    /// The date heading, when the page has none of its own (the reader with no days at all).
    var showsHeading = true

    private var inTheWay: String? { model.firstSummaryInTheWay }

    private var rows: [SetupChecklistRow] {
        model.setupProgress.readyChecklist(order: SummaryProviders.effective(model.config))
            .filter { $0.item != .claudeDesktop }
    }

    var body: some View {
        VStack(spacing: 12) {
            if showsHeading {
                Text(ReaderShellCopy.dayTitle(DayBoundaries.dayString(Date()), locale: .autoupdatingCurrent))
                    .font(ReaderTheme.serif(34))
                    .kerning(-0.5)
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 26)
            }
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: Theme.Space.row) {
                        if inTheWay == nil {
                            SetupBreathingDot(color: ReaderTheme.accent)
                        } else {
                            Circle().fill(ReaderTheme.faint).frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                        }
                        Text(SampleWeekCopy.waitingTitle)
                            .font(ReaderTheme.serif(20))
                            .foregroundStyle(ReaderTheme.text)
                    }
                    Text(inTheWay ?? SampleWeekCopy.waitingDetail)
                        .font(.callout)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in
                        FirstSummaryCheckRow(row: row)
                    }
                }
                Button(SampleWeekCopy.lookAgain) { model.lookAtSampleWeekAgain() }
                    .buttonStyle(.settingsLink)
            }
            .frame(maxWidth: Theme.ReaderWindow.cardWidth, alignment: .leading)
            .padding(.top, 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 28)
    }
}

/// One line of the waiting page's checklist, in the reader's own colours.
private struct FirstSummaryCheckRow: View {
    let row: SetupChecklistRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.row) {
            Image(systemName: row.kind == .on ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(row.kind == .on ? ReaderTheme.ok : ReaderTheme.faint)
                .accessibilityHidden(true)
            Text(row.title).foregroundStyle(ReaderTheme.text)
            Text(row.detail).foregroundStyle(ReaderTheme.muted)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// "Your day has started." on your Today, once, after the first summary lands (G4).
struct FirstSummaryArrivedLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(ReaderTheme.ok)
                .accessibilityHidden(true)
            Text(SampleWeekCopy.startedTitle)
                .foregroundStyle(ReaderTheme.text)
        }
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(ReaderTheme.okSoft))
        .transition(Theme.Motion.transition(
            .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
            reduceMotion: reduceMotion))
        .accessibilityElement(children: .combine)
    }
}

/// "Sample" beside the page's date heading while the reader shows the sample week (I7). It
/// stamps in, a little large and settling, the moment the sample is on screen; under Reduce
/// Motion it simply appears.
struct SamplePill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stamped = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles")
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(SampleWeekCopy.pill)
        }
        .font(ReaderTheme.Size.control.weight(.semibold))
        .foregroundStyle(ReaderTheme.accentInk)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.pill).fill(ReaderTheme.accentSoft))
        .scaleEffect(stamped || reduceMotion ? 1 : 1.35)
        .opacity(stamped ? 1 : 0)
        .onAppear {
            withAnimation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)) { stamped = true }
        }
        .accessibilityElement(children: .combine)
    }
}
