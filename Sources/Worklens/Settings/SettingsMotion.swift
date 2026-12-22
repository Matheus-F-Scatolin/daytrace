import SwiftUI

// Small motions the Settings pages share (F3, F4): a refusal shakes, a row that arrives or is
// pointed at lights up. Both honour Reduce Motion: no shake at all, and a light that comes and
// goes without a fade.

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

    /// The one light every Settings row uses: the accent wash and a thin accent line around it,
    /// for a moment each time `trigger` changes. A row just added, the row "Show it" scrolled to,
    /// or the one a route named. Bump `trigger` once the page has stopped scrolling.
    func settingsFlash(
        _ trigger: Int, cornerRadius: CGFloat = ReaderTheme.Radius.field, bleed: CGFloat = 0
    ) -> some View {
        modifier(SettingsFlash(trigger: trigger, cornerRadius: cornerRadius, bleed: bleed))
    }
}

/// When a light goes on after a scroll, and how long it stays.
enum SettingsLight {
    /// The page starts to scroll, and the light waits for it to land.
    static let afterScroll: Duration = .milliseconds(440)
    /// The same under Reduce Motion, where the page jumps.
    static let afterJump: Duration = .milliseconds(120)
    static let washIn = 0.12
    /// From the start of the light to the start of its fade.
    static let hold: Duration = .milliseconds(600)
    static let washOut = 0.45
}

private struct SettingsFlash: ViewModifier {
    let trigger: Int
    let cornerRadius: CGFloat
    /// How far the light reaches above and below the row.
    let bleed: CGFloat
    @State private var lit = false
    @State private var generation = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(ReaderTheme.accentSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(ReaderTheme.accent, lineWidth: 1.5))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -bleed)
                    .opacity(lit ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            )
            .onChange(of: trigger) { _, _ in
                generation += 1
                let mine = generation
                let reduce = reduceMotion
                withAnimation(reduce ? nil : .easeOut(duration: SettingsLight.washIn)) { lit = true }
                Task { @MainActor in
                    try? await Task.sleep(for: SettingsLight.hold)
                    guard mine == generation else { return }
                    withAnimation(reduce ? nil : .easeOut(duration: SettingsLight.washOut)) { lit = false }
                }
            }
    }
}
