import SwiftUI
import WorklensCore

/// The band above Today and Weeks while the reader shows the invented sample week (#349):
/// what you are looking at, what happens next (#350), and the way out.
///
/// The sample is never sent anywhere, so the ribbon only has to say it is not yours; the status
/// line under it is the menu's own wording for whatever is stopping your first summary, or the
/// wait itself beside a breathing dot (I1).
///
/// Three states (I1, I7): **opening** while the sample is still being built, with a spinner;
/// **reading**, the usual one; and **arrived**, once your first summary has landed while you
/// were reading: the band turns green, quotes it and offers **Show my day** rather than swapping
/// the page under your pointer.
struct SampleWeekRibbon: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var opening: Bool { model.sampleWeekOpening }
    private var offer: String? { model.sampleWeekOffer }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.section) {
            glyph
                .frame(width: 18)
            lines
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Space.section)
            buttons
        }
        .padding(.horizontal, Theme.Space.pane)
        .padding(.vertical, Theme.Space.section - 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(offer == nil ? ReaderTheme.accentSoft : ReaderTheme.okSoft)
        .overlay(alignment: .bottom) {
            Rectangle().fill(ReaderTheme.line).frame(height: 1)
        }
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: offer)
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: model.sampleWeekOfferKept)
        .animation(Theme.Motion.crossfade, value: opening)
    }

    @ViewBuilder
    private var glyph: some View {
        if opening {
            ProgressView().controlSize(.small)
        } else if offer != nil {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(ReaderTheme.ok)
                .transition(Theme.Motion.transition(
                    .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                    reduceMotion: reduceMotion))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "sparkles")
                .foregroundStyle(ReaderTheme.accentInk)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var lines: some View {
        VStack(alignment: .leading, spacing: 2) {
            if opening {
                Text(SampleWeekCopy.opening)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                Text(SampleWeekCopy.openingDetail)
                    .font(.callout)
                    .foregroundStyle(ReaderTheme.muted)
            } else if let offer {
                Text(SampleWeekCopy.arrivedTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                Text(offer)
                    .font(.callout)
                    .foregroundStyle(ReaderTheme.muted)
                    .lineLimit(2)
            } else {
                Text(SampleWeekCopy.ribbon)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                if let status = model.sampleWeekStatusLine {
                    HStack(spacing: 6) {
                        if SampleWeekHandoff.isWaiting(status) {
                            SetupBreathingDot(color: ReaderTheme.accent)
                        }
                        Text(status)
                    }
                    .font(.callout)
                    .foregroundStyle(ReaderTheme.muted)
                } else {
                    Text(SampleWeekCopy.ribbonDetail)
                        .font(.callout)
                        .foregroundStyle(ReaderTheme.muted)
                }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: Theme.Space.row) {
            if offer != nil {
                if model.sampleWeekOfferKept {
                    Button(SampleWeekCopy.showMyDay) { model.acceptSampleWeekOffer() }
                        .buttonStyle(.settings)
                } else {
                    Button(SampleWeekCopy.stayHere) { model.keepSampleWeekOpen() }
                        .buttonStyle(.settingsLink)
                    Button(SampleWeekCopy.showMyDay) { model.acceptSampleWeekOffer() }
                        .buttonStyle(.settingsPrimary)
                }
            } else {
                if model.sampleWeekSetupLeft {
                    Button(SampleWeekCopy.continueSetup) { model.continueSetup() }
                        .buttonStyle(.settings)
                }
                Button(SampleWeekCopy.leave) { model.leaveSampleWeek() }
                    .buttonStyle(.settings)
            }
        }
    }
}
