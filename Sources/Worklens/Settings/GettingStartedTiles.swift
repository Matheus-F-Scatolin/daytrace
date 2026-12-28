import SwiftUI
import WorklensCore

/// Getting started A: one Settings → General card, a single big button. A small drawing of what
/// it opens on top, the action as its title, one sentence under it. Hovering lifts the card,
/// washes it white, rims it in the accent and plays the drawing's own small motion; a click says
/// "Opening…" over the card for a moment while the thing opens. Under Reduce Motion nothing
/// moves: only colours and opacity change.
struct GettingStartedTile<Art: View>: View {
    let title: String
    let detail: String
    /// What the card says over itself just after the click, and what VoiceOver announces.
    let opening: String
    let action: () -> Void
    @ViewBuilder let art: (_ hovered: Bool) -> Art
    @State private var hovered = false
    @State private var busy = false
    @State private var settle: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                // The drawing shrinks on a card narrower than it is. At its fixed size it held the
                // three cards, and with them all of General, wider than a small window.
                GeometryReader { card in
                    art(hovered)
                        .scaleEffect(min(1, card.size.width / 180))
                        .frame(width: card.size.width, height: card.size.height)
                }
                .frame(height: 108)
                .background(ReaderTheme.rail)
                .clipped()
                .overlay(alignment: .bottom) { SettingsHairline() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(ReaderTheme.Size.rowTitle.weight(.medium))
                            .foregroundStyle(ReaderTheme.text)
                        Image(systemName: "arrow.right")
                            .font(ReaderTheme.Size.small.weight(.semibold))
                            .foregroundStyle(ReaderTheme.accentInk)
                            .offset(x: hovered && !reduceMotion ? 4 : 0)
                            .accessibilityHidden(true)
                    }
                    Text(detail)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 14)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .multilineTextAlignment(.leading)
            .overlay { veil }
        }
        .buttonStyle(GettingStartedTileStyle(hovered: hovered))
        .focusEffectDisabled()
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
        .onDisappear { settle?.cancel() }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }

    /// "Opening the sample week…" over the card, with a small spinner, for a moment.
    private var veil: some View {
        ZStack {
            ReaderTheme.canvas.opacity(0.9)
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(opening)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
            }
            .padding(.horizontal, 10)
        }
        .opacity(busy ? 1 : 0)
        .animation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.2), value: busy)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func open() {
        guard !busy else { return }
        busy = true
        AccessibilityNotification.Announcement(opening).post()
        action()
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            busy = false
        }
    }
}

/// The card around the tile: the list colour at rest, white with an accent rim and a soft shadow
/// under the pointer, lifted two points; it dips a little while held, and wears the accent ring
/// when the keyboard is on it.
private struct GettingStartedTileStyle: ButtonStyle {
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        GettingStartedTileBody(label: configuration.label, pressed: configuration.isPressed, hovered: hovered)
    }
}

private struct GettingStartedTileBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let hovered: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
        label
            .clipShape(shape)
            .background(shape.fill(hovered ? ReaderTheme.surface : ReaderTheme.list))
            .overlay(shape.strokeBorder(hovered ? ReaderTheme.accent.opacity(0.5) : ReaderTheme.line))
            .shadow(color: Color.black.opacity(hovered ? 0.08 : 0), radius: pressed ? 3 : 11, y: pressed ? 2 : 8)
            .overlay(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.card + 3)
                    .strokeBorder(ReaderTheme.accent, lineWidth: 2)
                    .padding(-3)
                    .opacity(focused ? 1 : 0)
            )
            .contentShape(shape)
            .offset(y: hovered && !pressed && !reduceMotion ? -2 : 0)
            .scaleEffect(Theme.Motion.pressScale(pressed, reduceMotion: reduceMotion, to: 0.985))
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: pressed)
            .animation(Theme.Motion.crossfade, value: focused)
    }
}

// MARK: - The three drawings

/// A drawing 180 by 92 points, everything placed from its top left corner as the prototype's
/// SVG placed it. Lifts and grows a little under the pointer.
private struct Miniature<Content: View>: View {
    let hovered: Bool
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) { content }
            .frame(width: 180, height: 92, alignment: .topLeading)
            .clipped()
            .scaleEffect(hovered && !reduceMotion ? 1.03 : 1)
            .offset(y: hovered && !reduceMotion ? -3 : 0)
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.35)), value: hovered)
            .accessibilityHidden(true)
    }
}

/// A rounded box at `x`, `y` in a `Miniature`.
private func box(
    _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color,
    radius: CGFloat = ReaderTheme.Radius.miniatureBlock
) -> some View {
    RoundedRectangle(cornerRadius: radius)
        .fill(color)
        .frame(width: width, height: height)
        .offset(x: x, y: y)
}

/// The window frame every drawing sits in: white, with the hairline around it.
private func windowFrame(_ x: CGFloat, _ width: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
        .fill(ReaderTheme.surface)
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment).strokeBorder(ReaderTheme.line))
        .frame(width: width, height: 80)
        .offset(x: x, y: 6)
}

private func family(_ index: Int) -> Color { Color(hex: AppPalette.family[index % AppPalette.family.count]) }

/// Show sample week: five days of coloured blocks; today's column lights up under the pointer.
struct SampleWeekArt: View {
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Miniature(hovered: hovered) {
            windowFrame(10, 160)
            box(83, 14, 26, 66, ReaderTheme.accentSoft, radius: ReaderTheme.Radius.chip)
                .opacity(hovered ? 1 : 0)
                .animation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.3), value: hovered)
            ForEach(Array(["M", "T", "W", "T", "F"].enumerated()), id: \.offset) { index, letter in
                Text(letter)
                    .font(ReaderTheme.Size.miniature)
                    .foregroundStyle(ReaderTheme.muted)
                    .offset(x: [25, 56, 87, 119, 151][index], y: 15)
            }
            box(18, 28, 22, 18, family(0)); box(18, 49, 22, 24, family(1))
            box(49, 28, 22, 30, family(4)); box(49, 61, 22, 12, family(2))
            box(86, 28, 20, 12, family(3)); box(86, 43, 20, 30, family(0))
            box(112, 28, 22, 22, family(5)); box(112, 53, 22, 20, family(4))
            box(143, 28, 22, 36, family(1)); box(143, 67, 22, 6, Color(hex: AppPalette.others))
        }
    }
}

/// Take the tour: a small Daytrace window; under the pointer the tour's spotlight and its card
/// travel from the chart to the menu-bar ring.
struct TourArt: View {
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Miniature(hovered: hovered) {
            windowFrame(10, 160)
            UnevenRoundedRectangle(topLeadingRadius: ReaderTheme.Radius.block, topTrailingRadius: ReaderTheme.Radius.block)
                .fill(ReaderTheme.rail)
                .frame(width: 159, height: 10)
                .offset(x: 10.5, y: 6.5)
            Circle()
                .strokeBorder(ReaderTheme.text, lineWidth: 1.4)
                .frame(width: 7, height: 7)
                .offset(x: 151.5, y: 8)
            Rectangle().fill(ReaderTheme.list).frame(width: 30, height: 69).offset(x: 10.5, y: 16.5)
            ForEach([26, 35, 44], id: \.self) { y in
                box(17, CGFloat(y), 17, 4, ReaderTheme.bar, radius: ReaderTheme.Radius.bar)
            }
            box(52, 58, 12, 20, family(4), radius: ReaderTheme.Radius.bar)
            box(70, 44, 12, 34, family(0), radius: ReaderTheme.Radius.bar)
            box(88, 52, 12, 26, family(1), radius: ReaderTheme.Radius.bar)
            box(106, 38, 12, 40, family(2), radius: ReaderTheme.Radius.bar)
            box(124, 62, 12, 16, family(3), radius: ReaderTheme.Radius.bar)
            // The spotlight and its card, moving together.
            ZStack(alignment: .topLeading) {
                Circle()
                    .fill(ReaderTheme.accent.opacity(0.14))
                    .overlay(Circle().strokeBorder(ReaderTheme.accent, lineWidth: 1.6))
                    .frame(width: 24, height: 24)
                box(26, -8, 38, 14, ReaderTheme.text, radius: ReaderTheme.Radius.miniatureBlock + 1)
                box(31, -2, 22, 2.5, ReaderTheme.surface, radius: ReaderTheme.Radius.bar)
            }
            .offset(x: 46, y: 30)
            .offset(x: hovered && !reduceMotion ? 96 : 0, y: hovered && !reduceMotion ? -31 : 0)
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6)), value: hovered)
        }
    }
}

/// Show welcome again: the welcome window's first page; under the pointer its ring turns and the
/// step dots fill one after another.
struct WelcomeArt: View {
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Miniature(hovered: hovered) {
            windowFrame(30, 120)
            ZStack {
                Circle().stroke(ReaderTheme.line, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(ReaderTheme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90 + (hovered && !reduceMotion ? 140 : 0)))
                    .animation(Theme.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.6)), value: hovered)
            }
            .frame(width: 20, height: 20)
            .offset(x: 80, y: 20)
            Capsule().fill(ReaderTheme.text).frame(width: 48, height: 5).offset(x: 66, y: 47)
            Capsule().fill(ReaderTheme.bar).frame(width: 64, height: 3.5).offset(x: 58, y: 56)
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(index == 0 || hovered ? ReaderTheme.accent : ReaderTheme.bar)
                    .frame(width: 5.2, height: 5.2)
                    .offset(x: 79.4 + CGFloat(index) * 8, y: 65.4)
                    .animation(
                        reduceMotion ? Theme.Motion.crossfade
                            : .easeOut(duration: 0.25).delay(hovered ? [0, 0.1, 0.25][index] : 0),
                        value: hovered
                    )
            }
            Capsule().fill(ReaderTheme.accentInk).frame(width: 36, height: 8).offset(x: 104, y: 73)
        }
    }
}
