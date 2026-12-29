import AppKit
import SwiftUI
import WorklensCore

/// The reader's tokens (reader redesign, 2026-09). The style copies the Claude desktop app: an
/// ivory canvas, a slightly darker rail, one terracotta accent, and colour used only as a label.
///
/// Every token is a dynamic `NSColor`, so light and dark follow the window's appearance with no
/// asset catalogue — the app has no SPM resources.
enum ReaderTheme {
    static let canvas = dynamic(light: 0xFAF9F5, dark: 0x262624)
    static let rail = dynamic(light: 0xF0EEE6, dark: 0x1F1E1D)
    /// Tooltips and meeting chips.
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x30302E)
    static let text = dynamic(light: 0x141413, dark: 0xF5F4EE)
    static let muted = dynamic(light: 0x73726C, dark: 0xA6A39A)
    static let faint = dynamic(light: 0xA8A69E, dark: 0x75736C)
    static let line = dynamic(light: 0xE6E3DA, dark: 0x3A3936)
    static let active = dynamic(light: 0xE6E1D3, dark: 0x3A3935)
    static let accent = Color(hex: 0xD97757)
    static let totalBar = dynamic(light: 0x3D3D3A, dark: 0xE8E6DC)
    /// The page being left, while the next one is built.
    static let turningOpacity = 0.45
    /// Text on an app-coloured block, in both appearances.
    static let ink = Color(hex: AppPalette.ink)
    static let others = Color(hex: AppPalette.others)
    /// Time recorded and not summarized yet. `ReaderFill` stripes it.
    static let waiting = bar.opacity(0.45)

    /// The date and week titles. New York, the system serif, is the bundled stand-in for the
    /// mock's Source Serif 4.
    static func serif(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .serif) }

    // #286: the rest of the settings prototype's `:root` block, light and dark.
    /// The Settings section list: a tone between the rail and the canvas. Also the Access card,
    /// the status line and the disclosures — the few things on those pages that are boxed.
    static let list = dynamic(light: 0xF5F4EE, dark: 0x222220)
    /// The accent as text: text buttons, the "needs a yes" pill.
    static let accentInk = dynamic(light: 0xB85C3E, dark: 0xE58F72)
    /// The accent as a wash: an inline confirm, a "needs a yes" pill, a lit row.
    static let accentSoft = dynamic(light: 0xF6E3DA, dark: 0x4A3129)
    static let ok = dynamic(light: 0x4E8A5A, dark: 0x86B88F)
    static let okSoft = dynamic(light: 0xE3EEDF, dark: 0x2C3A2D)
    /// A destructive button's text.
    static let warn = dynamic(light: 0xC0553A, dark: 0xE58F72)
    /// A switch that is off, a meter's track, a chart's bars.
    static let bar = dynamic(light: 0xD3CFC3, dark: 0x4A4945)
    /// Text fields and pickers.
    static let field = dynamic(light: 0xFFFFFF, dark: 0x1F1E1D)

    /// E8: wide enough that the window's three buttons sit inside the rail on recent macOS.
    static let railWidth: CGFloat = 76
    /// The Today column.
    static let columnWidth: CGFloat = 760
    /// #286: the Settings section list, and the column a Settings page is set in.
    static let listWidth: CGFloat = 208
    static let settingsColumnWidth: CGFloat = 640
    static let tooltipShadow = Color.black.opacity(0.12)

    /// The corners the reader and Settings draw, by what they round.
    enum Radius {
        /// A bar in the Usage chart.
        static let bar: CGFloat = 2
        /// A legend swatch on the Weeks page.
        static let swatch: CGFloat = 3
        static let chip: CGFloat = 5
        static let tooltip: CGFloat = 6
        /// A block on the Weeks grid, and the focus ring around a Today bar.
        static let block: CGFloat = 6
        /// A block in the welcome tour page's drawing of the sample week.
        static let miniatureBlock: CGFloat = 3
        static let segment: CGFloat = 7
        static let field: CGFloat = 8
        static let railItem: CGFloat = 9
        /// A status pill that wraps (F6): on one line it matches the capsule's ends.
        static let pill: CGFloat = 9
        static let panel: CGFloat = 10
        static let card: CGFloat = 12
        /// Today detail A's strip of the day, and a stretch on it.
        static let strip: CGFloat = 6
        static let stretch: CGFloat = 3
        /// A moment row's wash in the detail window.
        static let row: CGFloat = 8
    }

    /// The type sizes of the settings prototype, as roles (#286). Fixed points, like the rest of
    /// the reader: the window is drawn to the mock's measure.
    enum Size {
        static let pageTitle: Font = serif(32)
        static let listTitle: Font = serif(24)
        static let hero: Font = serif(44)
        static let rowTitle: Font = .system(size: 14)
        static let rowDetail: Font = .system(size: 12.5)
        static let groupLabel: Font = .system(size: 12.5, weight: .medium)
        static let control: Font = .system(size: 13)
        static let small: Font = .system(size: 12)
        static let chip: Font = .system(size: 11.5)
        /// The small chevron in a Settings menu's value box (C2a).
        static let menuChevron: Font = .system(size: 9, weight: .semibold)
        /// The hour labels down the side of the Weeks grid.
        static let axis: Font = .system(size: 11)
        /// The symbol over an empty page.
        static let emptyGlyph: Font = .system(size: 28, weight: .light)
        static let railIcon: Font = .system(size: 16, weight: .light)
        /// Today detail A: the app's name, its time, and one moment in the list.
        static let detailTitle: Font = serif(26)
        static let detailFigure: Font = .system(size: 20, weight: .semibold)
        static let moment: Font = .system(size: 13.5)
        /// What you type in the ⌘F field.
        static let findQuery: Font = .system(size: 15)
        /// The month's name under the date, and its ‹ ›.
        static let monthTitle: Font = serif(17)
        static let monthChevron: Font = .system(size: 11, weight: .semibold)
        /// The day letters in Getting started's small drawing of a week.
        static let miniature: Font = .system(size: 7)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// A tooltip card: a heading with its value on the right, then rows or a sentence. The waterfall
/// and the Weeks grid share it, so the two pages' hovers look the same.
struct ReaderTooltip: View {
    let title: String
    let value: String
    /// UX 26: the block or meeting clicked on Weeks, before anything else: its time in the accent,
    /// and what you were doing in it.
    var lead: (time: String, text: String?)? = nil
    /// What you were doing, in a line or two under the heading (#357). Wrapped at a fixed
    /// width, so a long summary grows the tooltip downwards rather than across the page.
    var detail: String? = nil
    var rows: [(label: String, value: String)] = []
    /// One muted row under `rows` for the ones they leave out: `6 more`, `25m`.
    var rest: (label: String, value: String)? = nil
    var sentences: [String] = []
    /// I2: what you were doing, several times over, each with the time it started. Said in
    /// place of `detail` when there are two or more.
    var moments: [(time: String, text: String)] = []
    /// E6: the row to pick out, by its label: the app you clicked on Weeks, inside Others.
    var highlightedRow: String? = nil
    /// E2: held open by a click. The whole summary shows, the card takes the pointer (so it can
    /// be read without closing), and an accent ring says it stays.
    var pinned = false
    /// E2: the summary shows whole even unpinned (the tour's stop holds it open for you).
    var showsWholeDetail = false
    /// E2: a line under a rule at the foot of a pinned card: how to close it.
    var footer: String? = nil
    /// E2: the value rolls from the last bar's figure to this one's as the card glides.
    var rollsValue = false
    /// False when a `ReaderMorphingTooltip` draws the card around this content, so the card can
    /// morph between bars while the content inside it crossfades.
    var chrome = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if chrome {
                content.readerTooltipChrome(pinned: pinned)
            } else {
                content
            }
        }
        // Only a pinned card takes the pointer: one that follows the pointer would catch it.
        .allowsHitTesting(pinned)
        .accessibilityElement(children: .combine)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(value).foregroundStyle(ReaderTheme.muted).monospacedDigit()
                    .contentTransition(rollsValue && !reduceMotion ? .numericText() : .opacity)
            }
            .font(ReaderTheme.Size.control)
            if let lead {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lead.time)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.accentInk)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let text = lead.text {
                        Text(text)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !moments.isEmpty || detail != nil || !rows.isEmpty || !sentences.isEmpty {
                        Rectangle().fill(ReaderTheme.line).frame(height: 1).padding(.top, 6)
                    }
                }
                .frame(width: 230, alignment: .leading)
            }
            if !moments.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(moments.enumerated()), id: \.offset) { _, moment in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(moment.time)
                                .font(ReaderTheme.Size.chip)
                                .monospacedDigit()
                                .foregroundStyle(ReaderTheme.muted)
                            Text(moment.text)
                                .lineLimit(pinned || showsWholeDetail ? nil : 3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(width: 230, alignment: .leading)
            } else if let detail {
                Text(detail)
                    .lineLimit(pinned || showsWholeDetail ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 230, alignment: .leading)
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let picked = row.label == highlightedRow
                        HStack(spacing: 18) {
                            Text(row.label)
                            Spacer(minLength: 0)
                            Text(row.value)
                                .foregroundStyle(picked ? ReaderTheme.text : ReaderTheme.muted)
                                .monospacedDigit()
                        }
                        .fontWeight(picked ? .semibold : .regular)
                    }
                    if let rest {
                        HStack(spacing: 18) {
                            Text(rest.label)
                            Spacer(minLength: 0)
                            Text(rest.value).monospacedDigit()
                        }
                        .foregroundStyle(ReaderTheme.muted)
                    }
                }
            }
            ForEach(sentences, id: \.self) { Text($0).foregroundStyle(ReaderTheme.muted) }
            if pinned, let footer {
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle().fill(ReaderTheme.line).frame(height: 1)
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill").accessibilityHidden(true)
                        Text(footer)
                    }
                    .font(ReaderTheme.Size.chip)
                    .foregroundStyle(ReaderTheme.faint)
                }
                .frame(width: 230, alignment: .leading)
            }
        }
        .font(ReaderTheme.Size.rowDetail)
        .foregroundStyle(ReaderTheme.text)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(minWidth: 176, alignment: .leading)
        .fixedSize()
    }
}

extension View {
    /// The tooltip card behind and around its content: the surface with its shadow, and the
    /// accent ring a pinned card wears.
    func readerTooltipChrome(pinned: Bool) -> some View {
        background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.surface)
                .shadow(color: ReaderTheme.tooltipShadow, radius: pinned ? 16 : 12, y: pinned ? 8 : 6)
        )
        .darkEdge(cornerRadius: ReaderTheme.Radius.panel, isShown: !pinned)
        .overlay(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel)
                .strokeBorder(ReaderTheme.accent.opacity(0.55), lineWidth: 1.5)
                .opacity(pinned ? 1 : 0)
        )
    }
}

extension View {
    /// A hairline just inside something that floats, in dark mode only: a black shadow barely
    /// lifts a dark card off a dark page. Light mode draws nothing.
    func darkEdge(cornerRadius: CGFloat, isShown: Bool) -> some View {
        modifier(DarkEdge(cornerRadius: cornerRadius, isShown: isShown))
    }
}

private struct DarkEdge: ViewModifier {
    let cornerRadius: CGFloat
    let isShown: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(ReaderTheme.line, lineWidth: 1)
                .opacity(isShown && colorScheme == .dark ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}

/// One tooltip card that glides from bar to bar and morphs into each bar's tooltip (the Today
/// chart), or from block to block on Weeks. The card takes the new content's size in the same
/// transaction that moves it, so the two travel together; inside, the old content fades out fast
/// as the card sets off and the new fades in as it settles, and both are clipped to the card, so
/// no text is ever drawn outside it or ahead of it. Under Reduce Motion the card jumps and the
/// new content crossfades in.
struct ReaderMorphingTooltip<Content: View>: View {
    /// What the content is of (the bar's `Waterfall.Step.id`, the block): a new value swaps the
    /// content, the same one updates it, wherever its bar has moved to.
    let id: AnyHashable
    let pinned: Bool
    /// How long the new content waits before it fades in: the glide's last stretch, unless the
    /// card is one line that has nowhere to travel.
    var settle = 0.12
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel)
        let key = "\(id)"
        SizedToCurrentLayout(current: key) {
            content
                .layoutValue(key: MorphingContentID.self, value: key)
                .id(id)
                .transition(transition)
        }
        .clipShape(shape)
        .readerTooltipChrome(pinned: pinned)
    }

    private var transition: AnyTransition {
        if reduceMotion {
            return .asymmetric(insertion: .opacity.animation(Theme.Motion.crossfade), removal: .identity)
        }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: Self.fadeIn).delay(settle)),
            removal: .opacity.animation(.easeOut(duration: Self.fadeOut))
        )
    }

    /// The old content is gone within the first moments of the glide…
    private static var fadeOut: Double { 0.07 }
    /// …and the new one comes in after `settle`, over this long.
    private static var fadeIn: Double { 0.16 }
}

private struct MorphingContentID: LayoutValueKey {
    static let defaultValue = ""
}

/// Sizes itself to the current content only, so content on its way out never holds the card
/// open; everything sits at the top leading corner.
private struct SizedToCurrentLayout: Layout {
    let current: String

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let shown = subviews.first { $0[MorphingContentID.self] == current } ?? subviews.last
        return shown?.sizeThatFits(.unspecified) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
        }
    }
}

/// The ‹ › pair around a serif title (D2). Hover washes in the rail colour; a press fills it one
/// step darker and dips to 0.9. At the end of the list the chevron stays dimmed and, given
/// `atEnd`, a click there calls it so the page can nudge its title instead of doing nothing.
struct ReaderChevron: View {
    let systemName: String
    let label: String
    /// E7: the key that does the same, beside the label in the hover help: `Previous day  ←`.
    var key: String?
    let enabled: Bool
    /// Pressed while there is nothing further this way.
    var atEnd: (() -> Void)?
    var font: Font = ReaderTheme.Size.rowTitle.weight(.medium)
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(font)
        }
        .buttonStyle(ReaderChevronStyle(hovered: hovered && enabled))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        // Over the disabled button, so VoiceOver still hears a dimmed button while a click on it
        // still answers.
        .overlay {
            if !enabled, let atEnd {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: atEnd)
                    .accessibilityHidden(true)
            }
        }
        .onHover { hovered = $0 }
        .help(key.map { "\(label)  \($0)" } ?? label)
        .accessibilityLabel(label)
    }
}

private struct ReaderChevronStyle: ButtonStyle {
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        ReaderChevronFace(label: configuration.label, hovered: hovered, pressed: configuration.isPressed)
    }
}

private struct ReaderChevronFace<Label: View>: View {
    let label: Label
    let hovered: Bool
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .frame(width: 28, height: 28)
            .foregroundStyle(hovered || pressed ? ReaderTheme.text : ReaderTheme.muted)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(pressed ? ReaderTheme.active : hovered ? ReaderTheme.rail : .clear)
            )
            .contentShape(Rectangle())
            .scaleEffect(Theme.Motion.pressScale(pressed, reduceMotion: reduceMotion, to: MotionToken.chevronPressScale))
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: pressed)
    }
}

/// A plain button that dips while held and springs back on `Theme.Motion.press`: the rail's icons.
/// Nothing scales under Reduce Motion.
struct ReaderPressStyle: ButtonStyle {
    var scale: Double = MotionToken.pressScale

    func makeBody(configuration: Configuration) -> some View {
        ReaderPressBody(label: configuration.label, pressed: configuration.isPressed, scale: scale)
    }
}

private struct ReaderPressBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let scale: Double
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(Theme.Motion.pressScale(pressed && isEnabled, reduceMotion: reduceMotion, to: scale))
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: pressed)
    }
}

extension View {
    /// Slides the view a few points toward `nudge.direction` and springs it back each time the
    /// nudge is bumped (D2): a title saying there is nothing further that way. Under Reduce
    /// Motion it dims and comes back instead, in the 0.15 s crossfade.
    func readerNudge(_ nudge: ReaderNudge) -> some View {
        modifier(ReaderNudgeModifier(nudge: nudge))
    }
}

private struct ReaderNudgeModifier: ViewModifier {
    let nudge: ReaderNudge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.keyframeAnimator(initialValue: 1.0, trigger: nudge.count) { view, opacity in
                view.opacity(opacity)
            } keyframes: { _ in
                LinearKeyframe(ReaderTheme.turningOpacity, duration: MotionToken.reducedDuration / 2)
                LinearKeyframe(1.0, duration: MotionToken.reducedDuration / 2)
            }
        } else {
            content.keyframeAnimator(initialValue: CGFloat(0), trigger: nudge.count) { view, x in
                view.offset(x: x)
            } keyframes: { _ in
                CubicKeyframe(CGFloat(nudge.direction * MotionToken.boundaryNudge), duration: 0.11)
                SpringKeyframe(0, duration: 0.27, spring: Theme.Motion.spring(.press))
            }
        }
    }
}

/// A bar, a stretch or a swatch in its colour. `ReaderTheme.waiting` is drawn with diagonal
/// stripes, so time with no summary is never read as an app's grey.
struct ReaderFill: View {
    let color: Color
    let radius: CGFloat

    private static let stripe: CGFloat = 4

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(color)
            .overlay {
                if color == ReaderTheme.waiting {
                    Canvas { context, size in
                        // 4 points of stripe and 4 of gap, measured across them.
                        let step = Self.stripe * 2 * 2.squareRoot()
                        var path = Path()
                        var x = -size.height
                        while x < size.width + size.height {
                            path.move(to: CGPoint(x: x, y: size.height))
                            path.addLine(to: CGPoint(x: x + size.height, y: 0))
                            x += step
                        }
                        context.stroke(path, with: .color(ReaderTheme.bar), lineWidth: Self.stripe)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: radius))
                    .allowsHitTesting(false)
                }
            }
    }
}
