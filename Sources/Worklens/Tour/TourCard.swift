import SwiftUI
import WorklensCore

/// The card beside the cut-out (#351): where you are, a heading, one or two sentences, the keys
/// as caps where the stop is about keys, and Back / Next / Skip.
///
/// Skip is on every tour since G1, the welcome window's included: it is offered after setup, not
/// in the middle of it, as it was under #357. On a step that asks you to click a rail button, Next and Back are gone while that button is cut out, and back when it
/// is not.
///
/// The same card sits in the reader window and in the panel under the menu-bar ring. It takes
/// the accessibility focus whenever the stop changes, and `TourController` announces the stop.
struct TourCard: View {
    @ObservedObject var tour: TourController
    let state: TourState
    /// Opens the troubleshooting section about a missing menu-bar icon.
    var openHelp: () -> Void = { AppModel.shared.openTroubleshooting(.menuBarIconMissing) }
    @AccessibilityFocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// G7: the stop whose words are on the card. It trails `state` for a moment while the card
    /// moves: the old words fade out inside the card, this swaps while nothing shows, and the new
    /// words fade in while the card is still travelling. `nil` until the card first appears,
    /// which shows `state` at once.
    @State private var shown: TourState?
    /// Whether the card's words are showing. They fade as one block inside the card, so they
    /// travel with it: nothing is drawn where the card used to be.
    @State private var wordsVisible = true

    /// Whether the stop on the card last found its view, kept while that stop's words fade out.
    /// The controller clears its own the moment the tour moves on, and the old stop asked that
    /// would put back the Back and Next a waiting step had hidden, growing the card in flight.
    @State private var anchorSeen = false

    private var current: TourState { shown ?? state }
    private var stop: TourStop { current.stop }
    private var anchorFound: Bool { current.index == state.index ? tour.anchorFound : anchorSeen }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                // G7: a bar with a segment per stop in place of "3 of 5"; the words stay as its
                // spoken label. It follows `state` at once, so it fills as the card sets off.
                TourProgressBar(index: state.index, count: TourState.stops.count)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.counter)
                Spacer(minLength: 8)
                if state.allowsSkip {
                    Button(TourCopy.skip) { tour.skip() }
                        .buttonStyle(.plain)
                        .font(ReaderTheme.Size.small)
                        .foregroundStyle(ReaderTheme.muted)
                }
            }
            words
                // The swap itself is not animated: the words are hidden when it happens, and an
                // animated swap would crossfade the old lines against the new ones.
                .animation(nil, value: current.index)
                .opacity(wordsVisible ? 1 : 0)
                // Words on their way out or not yet in take no clicks.
                .allowsHitTesting(wordsVisible)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card, style: .continuous)
                .fill(ReaderTheme.surface)
                .shadow(color: TourOverlayStyle.cardShadow, radius: 18, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card, style: .continuous)
                .strokeBorder(ReaderTheme.line)
        )
        // One position: SwiftUI hands a parent's move down to each leaf, and a leaf with its own
        // `.animation(_:value:)` (the progress bar's fill, Next's press) would run that move on
        // its own curve, so Next and the bar used to race ahead of the card. The group resolves
        // the card's position as one, on the overlay's spring.
        .geometryGroup()
        // One layer: the words, the fill and the border are drawn together and move together,
        // so no line can be left behind while the card glides to the next stop.
        .compositingGroup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TourCopy.cardLabel)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            shown = state
            focused = true
        }
        .onChange(of: tour.anchorFound, initial: true) { _, found in
            if current.index == state.index { anchorSeen = found }
        }
        // The new stop's view can be found while the old words are still fading, when the line
        // above does not record it; the swap catches it up, or leaving that stop would draw the
        // previous stop's answer.
        .onChange(of: current.index) { _, _ in
            if current.index == state.index { anchorSeen = tour.anchorFound }
        }
        // Keyed by the stop: a second press while the words are still out starts over from it.
        .task(id: state.index) { await follow(state) }
    }

    /// The title, the sentence, the key caps or the help link, and Back / Next.
    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(stop.title)
                .font(ReaderTheme.serif(20))
                .foregroundStyle(ReaderTheme.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focused)
            Text(stop.body(keys: tour.keys, menuBarFound: tour.menuBarFound))
                .font(ReaderTheme.Size.control)
                .foregroundStyle(ReaderTheme.text)
                .fixedSize(horizontal: false, vertical: true)
            let caps = stop.keyCaps(keys: tour.keys, menuBarFound: tour.menuBarFound)
            if !caps.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                        TourKeyCap(text: cap)
                    }
                }
                // The sentence above already names the shortcut; the caps are for the eye.
                .accessibilityHidden(true)
            }
            if stop.offersMenuBarHelp(menuBarFound: tour.menuBarFound) {
                Button(TourCopy.menuBarHelp, action: openHelp)
                    .buttonStyle(.settingsLink)
                    .font(ReaderTheme.Size.small)
            }
            HStack {
                if current.canGoNext(anchorFound: anchorFound) {
                    Button(TourCopy.back) { tour.back() }
                        .buttonStyle(.settings)
                        .disabled(!current.canGoBack(anchorFound: anchorFound))
                }
                Spacer(minLength: 8)
                if current.canGoNext(anchorFound: anchorFound) {
                    Button(current.nextLabel) { tour.next() }
                        .buttonStyle(.settingsPrimary)
                }
            }
            .padding(.top, 4)
        }
    }

    /// G7: the words of a new stop, faded through inside the card while it moves. The old words
    /// fade out fast, swap while nothing shows (the card's height then follows on the spring the
    /// card moves on), and the new ones fade in at once, so they arrive with the card rather
    /// than after it lands. Under Reduce Motion the words fade out and back in place and the card
    /// does not slide.
    private func follow(_ target: TourState) async {
        guard let from = shown else { return }
        guard from.index != target.index else {
            // Back to the stop still on the card before its words had gone (a quick Next and
            // Back, or → then ←): its words come back rather than staying hidden.
            if !wordsVisible {
                withAnimation(.easeOut(duration: TourMotion.contentFadeIn)) { wordsVisible = true }
                focused = true
            }
            return
        }
        let out: Animation = reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: TourMotion.contentFadeOut)
        let back: Animation = reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: TourMotion.contentFadeIn)
        withAnimation(out) { wordsVisible = false }
        try? await Task.sleep(for: .seconds(reduceMotion ? MotionToken.reducedDuration : TourMotion.contentFadeOut))
        guard !Task.isCancelled else { return }
        if reduceMotion {
            // The card resizes in place; nothing slides.
            shown = target
        } else {
            withAnimation(TourOverlay.move) { shown = target }
        }
        withAnimation(back) { wordsVisible = true }
        focused = true
    }
}

/// G7: where the tour is, as one segment per stop. The segments up to the stop on screen fill
/// with the accent, the newest one growing from its leading edge on the `select` spring; under
/// Reduce Motion it fills at once.
struct TourProgressBar: View {
    let index: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 4
    @ScaledMetric(relativeTo: .caption) private var segment: CGFloat = 18

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(TourMotion.segments(index: index, count: count).enumerated()), id: \.offset) { _, filled in
                Capsule()
                    .fill(ReaderTheme.bar)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(ReaderTheme.accent)
                            .scaleEffect(x: filled ? 1 : 0, anchor: .leading)
                    }
                    .frame(width: segment, height: height)
            }
        }
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: index)
    }
}

/// One key, drawn as a cap.
struct TourKeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(ReaderTheme.Size.control.weight(.medium))
            .foregroundStyle(ReaderTheme.text)
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip, style: .continuous)
                    .fill(ReaderTheme.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip, style: .continuous)
                    .strokeBorder(ReaderTheme.line)
            )
    }
}
