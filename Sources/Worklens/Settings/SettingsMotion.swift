import SwiftUI

// Small motions the Settings pages share (F3, F4): a refusal shakes, a row that arrives or is
// pointed at flashes the accent wash. Both honour Reduce Motion: no shake at all, and a flash
// that only fades.

extension View {
    /// A short sideways shake each time `trigger` changes; nothing under Reduce Motion, where the
    /// sentence beside the control says the same thing.
    func settingsShake(_ trigger: Int, reduceMotion: Bool) -> some View {
        keyframeAnimator(initialValue: 0.0, trigger: trigger) { content, x in
            content.offset(x: reduceMotion ? 0 : x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-6, duration: 0.076)
                LinearKeyframe(5, duration: 0.076)
                LinearKeyframe(-3, duration: 0.076)
                LinearKeyframe(2, duration: 0.076)
                LinearKeyframe(0, duration: 0.076)
            }
        }
    }

    /// The accent wash behind a row for a moment each time `trigger` changes: a row just added,
    /// or the row "Show it" scrolled to.
    func settingsFlash(_ trigger: Int, cornerRadius: CGFloat = ReaderTheme.Radius.field) -> some View {
        modifier(SettingsFlash(trigger: trigger, cornerRadius: cornerRadius))
    }
}

private struct SettingsFlash: ViewModifier {
    let trigger: Int
    let cornerRadius: CGFloat
    @State private var lit = false
    @State private var generation = 0

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(ReaderTheme.accentSoft)
                    .padding(.horizontal, -8)
                    .opacity(lit ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .onChange(of: trigger) { _, _ in
                generation += 1
                let mine = generation
                withAnimation(.easeOut(duration: 0.12)) { lit = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard mine == generation else { return }
                    withAnimation(.easeOut(duration: 0.45)) { lit = false }
                }
            }
    }
}
