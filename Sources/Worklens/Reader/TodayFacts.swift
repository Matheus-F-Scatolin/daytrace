import SwiftUI
import WorklensCore

/// The three facts above Today's chart. At rest they are the same line of words and figures;
/// pointed at, each says what it counts, and the longest focus block says when it was and in
/// which app while its bar lights up. A click there opens that bar with the block marked.
struct TodayFacts: View {
    let chart: Waterfall
    /// True while the longest focus block is pointed at (or has the keyboard).
    @Binding var litFocus: Bool
    let openFocus: () -> Void

    @State private var hovered: Int?
    /// The fact the card is under. It outlives the pointer, so the card fades out where it was.
    @State private var shown = 0
    @State private var cardVisible = false
    @FocusState private var focused: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `Waterfall.facts` keeps this order: active time, longest focus block, context switches.
    private static let focusIndex = 1

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(chart.facts.enumerated()), id: \.element.label) { index, fact in
                control(index, fact)
                    .anchorPreference(key: FactBounds.self, value: .bounds) { [index: $0] }
                    .onHover { inside in hover(index, inside) }
            }
        }
        .font(ReaderTheme.Size.control)
        // The room around each fact answers the pointer and takes no space of its own.
        .padding(.vertical, -Self.reach)
        .overlayPreferenceValue(FactBounds.self) { bounds in
            GeometryReader { geometry in
                if let anchor = bounds[shown], let text = explanation(shown) {
                    let fact = geometry[anchor]
                    // A point under the fact's middle, which the card hangs from.
                    Color.clear.frame(width: 0, height: 0)
                        .overlay(alignment: .top) { card(text) }
                        .offset(x: fact.midX, y: fact.maxY + 1)
                }
            }
            .allowsHitTesting(false)
        }
        .onChange(of: opened) { old, new in present(new, from: old) }
        .onDisappear { litFocus = false }
    }

    private static let reach: CGFloat = 7

    private var opened: Int? {
        guard let index = hovered ?? focused, explanation(index) != nil else { return nil }
        return index
    }

    @ViewBuilder
    private func control(_ index: Int, _ fact: (label: String, value: String)) -> some View {
        let words = HStack(spacing: 5) {
            Text(fact.label).foregroundStyle(ReaderTheme.muted)
            Text(fact.value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.text)
                // E1: 5h 12m rolls to 3h 48m as the day turns.
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: fact.value)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Self.reach)
        .contentShape(Rectangle())
        if index == Self.focusIndex, chart.focusBar != nil {
            Button {
                hovered = nil
                focused = nil
                openFocus()
            } label: { words }
                .buttonStyle(.plain)
                .focused($focused, equals: index)
                .accessibilityElement(children: .combine)
                .accessibilityHint(explanation(index) ?? "")
        } else {
            words
                .focusable(interactions: .activate)
                .focused($focused, equals: index)
                .accessibilityElement(children: .combine)
                .accessibilityHint(explanation(index) ?? "")
        }
    }

    /// What the card says. Nil for the longest focus block on a day without one.
    private func explanation(_ index: Int) -> String? {
        switch index {
        case 0:
            return ReaderShellCopy.activeTimeMeaning
        case Self.focusIndex:
            guard let focus = chart.focus, chart.focusBar != nil,
                  let range = chart.focusRange(timeZone: .current, locale: .autoupdatingCurrent),
                  let app = chart.names[focus.appKey] else { return nil }
            return ReaderShellCopy.focusWhen(range, app: app, skips: chart.focusSkips)
        default:
            return ReaderShellCopy.contextSwitchesMeaning
        }
    }

    private func card(_ text: String) -> some View {
        ReaderMorphingTooltip(id: "\(shown)", pinned: false, settle: 0.06) {
            Text(text)
                .font(ReaderTheme.Size.rowDetail)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.text)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .fixedSize()
        }
        .fixedSize()
        .opacity(cardVisible ? 1 : 0)
        .accessibilityHidden(true)
    }

    /// The pointer crossing from one fact to the next leaves the first before it is said to be on
    /// the second, or after. The leaving waits a turn, so the card glides rather than blinking.
    private func hover(_ index: Int, _ inside: Bool) {
        if inside {
            hovered = index
        } else {
            Task { @MainActor in
                if hovered == index { hovered = nil }
            }
        }
    }

    private func present(_ new: Int?, from old: Int?) {
        litFocus = new == Self.focusIndex
        guard let new else {
            withAnimation(Theme.Motion.crossfade) { cardVisible = false }
            return
        }
        if old == nil || !cardVisible {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { shown = new }
            withAnimation(Theme.Motion.crossfade) { cardVisible = true }
        } else {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select)) { shown = new }
        }
    }
}

private struct FactBounds: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]

    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}
