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

    /// G7: the stop whose words are on the card. It trails `state` while the card moves: the old
    /// words fade out, this swaps while nothing is showing, and the new ones fade in once the
    /// card has settled. `nil` until the card first appears, which shows `state` at once.
    @State private var shown: TourState?
    @State private var phase: ContentPhase = .shown

    /// Where the card's words are in a move between stops.
    private enum ContentPhase: Equatable {
        /// On the card, at rest.
        case shown
        /// Fading out, drifting toward the way the tour is going (`1` forward, `-1` back).
        case leaving(Int)
        /// Gone, waiting a little low for the card to settle before rising in.
        case waiting
    }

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
            Text(stop.title)
                .font(ReaderTheme.serif(20))
                .foregroundStyle(ReaderTheme.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focused)
                .modifier(arrival(0))
            Text(stop.body(keys: tour.keys, menuBarFound: tour.menuBarFound))
                .font(ReaderTheme.Size.control)
                .foregroundStyle(ReaderTheme.text)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(arrival(1))
            let caps = stop.keyCaps(keys: tour.keys, menuBarFound: tour.menuBarFound)
            if !caps.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                        TourKeyCap(text: cap)
                    }
                }
                // The sentence above already names the shortcut; the caps are for the eye.
                .accessibilityHidden(true)
                .modifier(arrival(2))
            }
            if stop.offersMenuBarHelp(menuBarFound: tour.menuBarFound) {
                Button(TourCopy.menuBarHelp, action: openHelp)
                    .buttonStyle(.settingsLink)
                    .font(ReaderTheme.Size.small)
                    .modifier(arrival(2))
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
            .modifier(arrival(3))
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

    /// G7: the words of a new stop, in three beats. Out (fast, drifting the way the tour goes),
    /// swap while nothing shows — the card's height follows on the same spring the card moves on —
    /// then in, line by line, once the card has settled. Under Reduce Motion it is one crossfade.
    private func follow(_ target: TourState) async {
        guard let from = shown else { return }
        guard from.index != target.index else {
            // Back to the stop still on the card before its words had gone (a quick Next and
            // Back, or → then ←): its words come back rather than staying hidden.
            if phase != .shown {
                phase = .shown
                focused = true
            }
            return
        }
        if reduceMotion {
            withAnimation(Theme.Motion.crossfade) { shown = target }
            focused = true
            return
        }
        phase = .leaving(TourMotion.direction(from: from.index, to: target.index))
        try? await Task.sleep(for: .seconds(TourMotion.contentFadeOut))
        guard !Task.isCancelled else { return }
        phase = .waiting
        withAnimation(Theme.Motion.entrance) { shown = target }
        try? await Task.sleep(for: .seconds(TourMotion.settle))
        guard !Task.isCancelled else { return }
        phase = .shown
        focused = true
    }

    /// The line at `position` (0 for the title) fading out with the rest and back in after the
    /// lines above it.
    private func arrival(_ position: Int) -> TourCardLine {
        switch phase {
        case .shown:
            return TourCardLine(
                visible: true, offset: .zero,
                animation: .easeOut(duration: TourMotion.contentFadeIn)
                    .delay(TourMotion.fadeInDelay(position)))
        case let .leaving(way):
            return TourCardLine(
                visible: false, offset: CGSize(width: TourMotion.contentNudge * Double(way), height: 0),
                animation: .easeOut(duration: TourMotion.contentFadeOut))
        case .waiting:
            return TourCardLine(
                visible: false, offset: CGSize(width: 0, height: TourMotion.contentRise), animation: nil)
        }
    }
}

/// One line of the card in a move between stops (G7): its opacity and drift, on its own timing.
private struct TourCardLine: ViewModifier {
    let visible: Bool
    let offset: CGSize
    let animation: Animation?

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(offset)
            // Words on their way out or not yet in take no clicks.
            .allowsHitTesting(visible)
            .animation(animation, value: visible)
            .animation(animation, value: offset)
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
