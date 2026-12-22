import SwiftUI
import WorklensCore

/// E1: how a turned page moves. A title that slides the way you travelled, and a dim that waits
/// until a page is actually slow before it shows.

extension MotionCurve {
    /// The curve as SwiftUI runs it.
    var animation: Animation {
        switch self {
        case let .easeOut(duration):
            return .easeOut(duration: duration)
        case let .spring(response, damping):
            return .spring(response: response, dampingFraction: damping)
        }
    }
}

/// A serif title that pushes when its page turns: the old words leave the way you travelled and
/// the new ones come in from the other side, overlapping, in 0.24 s. Keyed on the page's
/// `YYYY-MM-DD`, so the direction is the key's, and a title whose words change on the same page
/// (a new day, a new language) swaps without sliding. Under Reduce Motion the two crossfade in
/// place. A turn that arrives while the last is still sliding (an arrow held down) swaps the words
/// at full strength with no slide, and VoiceOver is told only the page you stop on.
struct ReaderTurningTitle: View {
    /// The page's day or Monday.
    let key: String
    let text: String
    let size: CGFloat
    let kerning: CGFloat

    @State private var shown: String
    @State private var shownKey: String
    @State private var previous: String?
    @State private var sign: Double = 0
    @State private var turns = 0
    @State private var pace = ReaderTurnPace()
    /// The last turn swapped in place, so whatever the slide before it still had to run is not drawn.
    @State private var swapped = false
    /// Every turn, slid or not: what the announcement waits on.
    @State private var stops = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(key: String, text: String, size: CGFloat, kerning: CGFloat) {
        self.key = key
        self.text = text
        self.size = size
        self.kerning = kerning
        _shown = State(initialValue: text)
        _shownKey = State(initialValue: key)
    }

    var body: some View {
        // Read here, on the main actor: the animator's content closure runs off it.
        let travel = reduceMotion ? 0 : sign * ReaderMotion.titleSlide
        let leaving = previous
        let inPlace = swapped
        let size = size
        let kerning = kerning
        return Self.label(shown, size: size, kerning: kerning)
            .keyframeAnimator(initialValue: 0.0, trigger: turns) { view, progress in
                // `remaining` runs 1 → 0: all old title at 1, all new title at 0.
                let remaining = inPlace ? 0 : progress
                view
                    .offset(x: CGFloat(-travel * remaining))
                    .opacity(1 - remaining)
                    .overlay {
                        if let leaving, remaining > 0 {
                            Self.label(leaving, size: size, kerning: kerning)
                                .fixedSize()
                                .offset(x: CGFloat(travel * (1 - remaining)))
                                .opacity(remaining)
                                .accessibilityHidden(true)
                        }
                    }
            } keyframes: { _ in
                MoveKeyframe(1.0)
                LinearKeyframe(
                    0.0,
                    duration: reduceMotion ? MotionToken.reducedDuration : ReaderMotion.titleDuration,
                    timingCurve: .easeOut
                )
            }
            .onChange(of: "\(key)|\(text)") { _, _ in
                let turn = ReaderTurn.between(shownKey, key)
                let slides = turn != .none && pace.slides(at: Date())
                previous = slides ? shown : nil
                sign = turn.sign
                shown = text
                shownKey = key
                guard turn != .none else { return }
                swapped = !slides
                if slides { turns += 1 }
                stops += 1
            }
            .task(id: stops) {
                guard stops > 0 else { return }
                try? await Task.sleep(for: .seconds(ReaderMotion.titleRest))
                if !Task.isCancelled { AccessibilityNotification.Announcement(shown).post() }
            }
    }

    nonisolated private static func label(_ words: String, size: CGFloat, kerning: CGFloat) -> some View {
        Text(words)
            .font(ReaderTheme.serif(size))
            .kerning(kerning)
            .foregroundStyle(ReaderTheme.text)
            .multilineTextAlignment(.center)
    }
}

extension View {
    /// The page being left, dimmed while the next one builds (`AppModel.readerIsTurning`), but
    /// only once that has taken longer than `ReaderMotion.turningDelay`: a page already built
    /// swaps with no dim, so stepping quickly never flickers.
    func readerTurningDim(_ turning: Bool) -> some View {
        modifier(ReaderTurningDim(turning: turning))
    }
}

private struct ReaderTurningDim: ViewModifier {
    let turning: Bool
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(dimmed ? ReaderTheme.turningOpacity : 1)
            .animation(Theme.Motion.crossfade, value: dimmed)
            .task(id: turning) {
                guard turning else {
                    dimmed = false
                    return
                }
                try? await Task.sleep(for: .seconds(ReaderMotion.turningDelay))
                if !Task.isCancelled { dimmed = true }
            }
    }
}
