import SwiftUI
import WorklensCore

/// The icon-only rail down the reader's left edge (reader redesign): Today, Weeks, and the
/// Settings gear at its foot.
struct ReaderRail: View {
    /// E8: the rail runs up under the window's own buttons, which span about 70 pt from the
    /// window's edge (a little more on recent macOS), so the token is the 76 pt the spec asked
    /// for: the third button never straddles the page's edge.
    static let width: CGFloat = ReaderTheme.railWidth
    /// E8: how far down the lens sits, clear of the window buttons above it.
    static let topInset: CGFloat = 40

    @ObservedObject var model: AppModel
    /// D3: the one active square, shared by every item, so it glides between them.
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which item is lit: a reading place, or the gear while Settings is open.
    private var lit: ReaderPlace? {
        model.settingsSection == nil ? model.readerPlace : nil
    }

    var body: some View {
        VStack(spacing: 6) {
            // E8: live, and a button: capturing, paused or stopped, with Pause, Resume and
            // Capture now behind a click.
            // Its caption has a slot of its own, so pausing never moves the items under it.
            ReaderLensControl(model: model)
                .padding(.bottom, 4)
                // Its hover label is drawn over the items below it.
                .zIndex(1)
            ForEach(ReaderPlace.allCases) { place in
                ReaderRailItem(
                    symbolName: place.symbolName,
                    title: place.title,
                    // E7: ⌘1 and ⌘2, beside the name, as Settings carries ⌘,.
                    hint: place == .today ? "\u{2318}1" : "\u{2318}2",
                    isActive: model.settingsSection == nil && model.readerPlace == place,
                    badge: false,
                    accessibilityLabel: place.title,
                    highlight: highlight
                ) {
                    // #286: a rail place always leaves Settings, whichever page it lands on.
                    model.closeSettings()
                    if place == .today { model.showToday() } else { model.show(place) }
                }
                // #357: the tour cuts this out and waits for you to click it.
                .tourAnchor(place == .weeks ? .openWeeks : nil)
            }
            Spacer(minLength: 0)
            // H5: an update waiting for you, above the gear.
            UpdateReadyPill(flow: model.updateFlow)
            // #286: Settings, at the rail's foot. Not a `ReaderPlace` — the two above stay the
            // reading places — and lit with only the soft square the places get, never a solid
            // terracotta tile. The dot is the needs-you dot the section list carries too.
            ReaderRailItem(
                symbolName: "gearshape",
                title: String(localized: "Settings", comment: "Rail item"),
                hint: "\u{2318},",
                isActive: model.settingsSection != nil,
                badge: model.settingsNeedsYou != nil,
                accessibilityLabel: model.settingsNeedsYou != nil
                    ? String(localized: "Settings, something needs you", comment: "VoiceOver")
                    : String(localized: "Settings", comment: "Rail item"),
                highlight: highlight
            ) {
                if model.settingsSection == nil { model.openSettings() }
            }
            .tourAnchor(.askClaude)
        }
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: lit)
        .padding(.top, Self.topInset)
        .padding(.bottom, 14)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(ReaderTheme.rail)
        // E8: up to the window's top edge, under the transparent title bar.
        .ignoresSafeArea(.container, edges: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Daytrace", comment: "VoiceOver"))
    }
}

private struct ReaderRailItem: View {
    let symbolName: String
    let title: String
    /// The shortcut, beside the name in the hover label: Settings' ⌘,.
    var hint: String?
    let isActive: Bool
    let badge: Bool
    let accessibilityLabel: String
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(ReaderTheme.Size.railIcon)
                .foregroundStyle(isActive || hovered ? ReaderTheme.text : ReaderTheme.muted)
                .frame(width: 38, height: 38)
                .background {
                    // D2/D3: a hover wash, so the pointer finds the tile before the click; it
                    // fades in over 100 ms and out over 180 ms, under the sliding active square.
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem)
                        .fill(ReaderTheme.active.opacity(hovered && !isActive ? 0.55 : 0))
                        .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
                }
                .background {
                    if isActive {
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem)
                            .fill(ReaderTheme.active)
                            .slidingSelection("rail.active", in: highlight, reduceMotion: reduceMotion)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if badge {
                        Circle().fill(ReaderTheme.accent)
                            .frame(width: 6, height: 6)
                            .padding(8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle(scale: MotionToken.railPressScale))
        .onHover { hovered = $0 }
        // The label beside the icon, the moment the pointer is on it: the rail carries no text of
        // its own, so waiting for the system tooltip's delay would leave every icon unnamed.
        .readerRailLabel(title, hint: hint, shown: hovered)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

extension View {
    /// The rail's hover label, beside whatever it names: an item's name and shortcut, or what a
    /// click on the lens does. `inset` is how far this view's leading edge is from an item's, so
    /// every label starts on one line down the rail.
    func readerRailLabel(_ title: String, hint: String?, shown: Bool, inset: CGFloat = 0) -> some View {
        modifier(ReaderRailLabel(text: hint.map { "\(title)  \($0)" } ?? title, shown: shown, inset: inset))
    }
}

private struct ReaderRailLabel: ViewModifier {
    let text: String
    let shown: Bool
    let inset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if shown {
                    ZStack(alignment: .leading) {
                        // The words cross-fade when a click changes what the next one does.
                        Text(text)
                            .font(ReaderTheme.Size.small)
                            .foregroundStyle(ReaderTheme.text)
                            .fixedSize()
                            .id(text)
                            .transition(.opacity)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip).fill(ReaderTheme.surface)
                            .shadow(color: ReaderTheme.tooltipShadow, radius: 8, y: 3)
                    )
                    .fixedSize()
                    .animation(.easeOut(duration: MotionToken.reducedDuration), value: text)
                    .offset(x: 48 - inset)
                    // D3: it slides out from beside the icon as it fades in.
                    .transition(Theme.Motion.transition(
                        .opacity.combined(with: .offset(x: -MotionToken.railLabelSlide)),
                        reduceMotion: reduceMotion
                    ))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .animation(Theme.Motion.wash(entering: shown, reduceMotion: reduceMotion), value: shown)
    }
}
