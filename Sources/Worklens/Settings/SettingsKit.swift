import AppKit
import SwiftUI
import WorklensCore

// The pieces every Settings page is built from (#286), in the ivory style of the reader: open
// hairline rows on the canvas — a label and a one-line description on the left, the control on
// the right — small muted group labels above them, and terracotta as the only accent. The one
// boxed group is Capture's Access card (`SettingsCard`).

/// A small muted label, an optional sentence under it, and a column of rows with a hairline above
/// the first. `trailing` sits at the label's right edge — a count, a "Copy as CSV".
struct SettingsGroup<Content: View, Trailing: View>: View {
    var label: String?
    var note: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(
        _ label: String? = nil,
        note: String? = nil,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.note = note
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if label != nil || !(Trailing.self == EmptyView.self) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if let label {
                        Text(label)
                            .font(ReaderTheme.Size.groupLabel)
                            .foregroundStyle(ReaderTheme.muted)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    trailing
                }
                .padding(.bottom, 6)
            }
            if let note {
                Text(note)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .overlay(alignment: .top) { SettingsHairline() }
        }
        // D6: a page's groups rise in, one after another, as it opens.
        .modifier(SettingsRise())
    }
}

extension SettingsGroup where Trailing == EmptyView {
    init(_ label: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(label, note: note, trailing: { EmptyView() }, content: content)
    }
}

/// One hairline, in the line colour.
struct SettingsHairline: View {
    var body: some View {
        Rectangle().fill(ReaderTheme.line).frame(height: 1).accessibilityHidden(true)
    }
}

/// Whether a row draws the hairline under itself. Everywhere but inside the Access card, whose
/// border is the last row's edge.
private struct RowLineKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var settingsRowLine: Bool {
        get { self[RowLineKey.self] }
        set { self[RowLineKey.self] = newValue }
    }
}

/// A sentence under a row's description: why it is locked, or what a refused value said.
struct SettingsRowNote: Equatable {
    /// `ok` is for a moment, not a state (B8): "Synced just now" or "Verified just now" in green,
    /// settling back to muted.
    enum Tone { case muted, attention, ok }
    let text: String
    var tone: Tone = .muted

    var color: Color {
        switch tone {
        case .muted: return ReaderTheme.muted
        case .attention: return ReaderTheme.warn
        case .ok: return ReaderTheme.ok
        }
    }
}

/// One row: the title and its one-line description on the left, the control on the right, and a
/// hairline under it. `leading` is the provider glyph on Connections; `note` is the lock
/// sentence or a refused value's error.
struct SettingsRow<Control: View, Leading: View>: View {
    let title: String
    var detail: String?
    var note: SettingsRowNote?
    /// The detail's colour: muted, or green for a moment after something worked (B8).
    var detailTone: SettingsRowNote.Tone = .muted
    var minHeight: CGFloat = 56
    @ViewBuilder var leading: Leading
    @ViewBuilder var control: Control
    @Environment(\.settingsRowLine) private var drawsLine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ title: String,
        detail: String? = nil,
        note: SettingsRowNote? = nil,
        detailTone: SettingsRowNote.Tone = .muted,
        minHeight: CGFloat = 56,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.detail = detail
        self.note = note
        self.detailTone = detailTone
        self.minHeight = minHeight
        self.leading = leading()
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            HStack(alignment: .center, spacing: 12) {
                leading
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(ReaderTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(ReaderTheme.Size.rowDetail)
                            .foregroundStyle(SettingsRowNote(text: detail, tone: detailTone).color)
                            .fixedSize(horizontal: false, vertical: true)
                            // A new fact cross-fades in rather than snapping (B8).
                            .contentTransition(.opacity)
                            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: detail)
                            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: detailTone)
                    }
                    if let note {
                        Text(note.text)
                            .font(ReaderTheme.Size.rowDetail)
                            .foregroundStyle(note.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                            .contentTransition(.opacity)
                            .transition(.opacity)
                    }
                }
                // A note arriving, changing or leaving fades instead of snapping (D4).
                .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: note)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 10) { control }
                .fixedSize()
                // D7: the check that says this row's control was saved, just left of it, taking
                // no room of its own.
                .overlay(alignment: .leading) {
                    SettingsSavedCheck(title: title)
                        .alignmentGuide(.leading) { $0[.trailing] + 8 }
                }
        }
        .padding(.vertical, 12)
        .frame(minHeight: minHeight)
        .overlay(alignment: .bottom) { if drawsLine { SettingsHairline() } }
    }
}

extension SettingsRow where Leading == EmptyView {
    init(
        _ title: String,
        detail: String? = nil,
        note: SettingsRowNote? = nil,
        detailTone: SettingsRowNote.Tone = .muted,
        minHeight: CGFloat = 56,
        @ViewBuilder control: () -> Control
    ) {
        self.init(
            title, detail: detail, note: note, detailTone: detailTone, minHeight: minHeight,
            leading: { EmptyView() }, control: control
        )
    }
}

/// The one boxed group: Capture's Access card. Rows inside it lose their own hairline and get a
/// divider between them instead, so the card's border is the last row's edge.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        _VariadicView.Tree(CardLayout()) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).fill(ReaderTheme.list))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
            .environment(\.settingsRowLine, false)
    }

    private struct CardLayout: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.offset) { index, child in
                    if index > 0 { SettingsHairline() }
                    child
                }
            }
        }
    }
}

// MARK: - Controls

/// The switch: a terracotta track when on, the bar colour when off, a white knob (D2). The knob
/// travels on `Theme.Motion.press` and widens from 16 to 20 pt while held, toward the middle;
/// the track's colour crossfades. Under Reduce Motion the knob jumps and keeps its width.
struct SettingsSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            EmptyView()
        }
        .buttonStyle(SettingsSwitchTrackStyle(isOn: configuration.isOn))
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// The switch's track and knob, drawn as a button style so the knob can read the press.
private struct SettingsSwitchTrackStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        SettingsSwitchTrack(isOn: isOn, isPressed: configuration.isPressed)
    }
}

private struct SettingsSwitchTrack: View {
    let isOn: Bool
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 36
    private static let height: CGFloat = 21
    private static let inset: CGFloat = 2.5
    private static let knob: CGFloat = 16
    private static let squish: CGFloat = 20

    var body: some View {
        let held = isPressed && isEnabled && !reduceMotion
        let knobWidth = held ? Self.squish : Self.knob
        let travel = Self.width - 2 * Self.inset - knobWidth
        ZStack(alignment: .leading) {
            Capsule()
                .fill(isOn ? ReaderTheme.accent : ReaderTheme.bar)
                .animation(Theme.Motion.crossfade, value: isOn)
            Capsule()
                .fill(Color.white)
                .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                .frame(width: knobWidth, height: Self.knob)
                .offset(x: Self.inset + (isOn ? travel : 0))
                .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.press), value: isOn)
                .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.press), value: held)
        }
        .frame(width: Self.width, height: Self.height)
        .contentShape(Capsule())
    }
}

/// A switch with no visible label: the row carries the words.
struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(SettingsSwitchStyle())
    }
}

/// The segmented control: a rail-toned track, the selected segment in terracotta.
///
/// The fill moves on the click, not when the saved value comes back from the reload around the
/// save (`PendingChoice`). A `pick` that returns false was refused, and the fill goes back.
struct SettingsSegmented<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    let selection: Value
    /// True: saved, hold the pick until `selection` agrees. False: refused. Nil: not a save, so
    /// nothing is held and `selection` is drawn as it comes.
    let pick: (Value) -> Bool?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// D3: one terracotta fill that glides to the chosen segment instead of each one blinking.
    @Namespace private var highlight
    @State private var choice = PendingChoice<Value>()

    /// `pick` may return the `Bool` a save returns, and false puts the fill back on `selection`.
    /// Any other result (setting the view's own state, starting a `Task`) holds nothing: a value
    /// set in place is drawn at once anyway, and work that may yet fail is shown when it is done.
    init<Result>(
        label: String, options: [(value: Value, title: String)], selection: Value,
        pick: @escaping (Value) -> Result
    ) {
        self.label = label
        self.options = options
        self.selection = selection
        self.pick = { pick($0) as? Bool }
    }

    private var shown: Value { choice.shown(saved: selection) }

    private var selectedIndex: Int? {
        options.firstIndex { $0.value == shown }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                SettingsSegment(title: option.title, selected: option.value == shown) {
                    guard choice.pick(option.value, saved: selection) else { return }
                    if pick(option.value) != true { choice.refused() }
                }
                .matchedGeometryEffect(id: index, in: highlight, isSource: true)
            }
        }
        // D3: the fill is one view that always exists and follows the chosen segment's frame, so
        // a change never shows two pills (a fill per segment faded one in while the other left).
        // It carries its own white copy of every title, clipped to the pill: the segments below
        // stay muted, so white text is only ever drawn where the pill is, and a title turns white
        // exactly as the sliding pill reaches it rather than before. Under Reduce Motion it takes
        // a new identity per segment instead, so the old fill fades out where it was and the new
        // one fades in where it lands: a crossfade, no slide.
        .overlay {
            if let index = selectedIndex {
                ZStack {
                    pill(at: index, ReaderTheme.accent)
                    ZStack {
                        ForEach(Array(options.enumerated()), id: \.offset) { segment, option in
                            Text(option.title)
                                .font(ReaderTheme.Size.control)
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                // Fills the segment's frame and centres in it, as the segment's
                                // own title does; at its own size it sat in a corner of it.
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .matchedGeometryEffect(
                                    id: segment, in: highlight, properties: .frame, isSource: false)
                        }
                    }
                    .mask { pill(at: index, .black) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(reduceMotion ? index : 0)
                .transition(.opacity)
            }
        }
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: shown)
        .onChange(of: selection) { _, saved in choice.settle(saved: saved) }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem).fill(ReaderTheme.rail))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem).strokeBorder(ReaderTheme.line))
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    /// The pill at the segment at `index`, on the frame the segment reports.
    private func pill(at index: Int, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
            .fill(color)
            .matchedGeometryEffect(id: index, in: highlight, properties: .frame, isSource: false)
    }
}

/// One segment: its text darkens from muted under the pointer and dips while held. The shared
/// fill `SettingsSegmented` draws slides over it when it is chosen, with the white title (D3).
private struct SettingsSegment: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ReaderTheme.Size.control)
                // Never white here: the pill above draws the chosen title white, clipped to itself,
                // so a title flipping colour before the pill reaches it cannot show on the track.
                .foregroundStyle(hovered && isEnabled ? ReaderTheme.text : ReaderTheme.muted)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle())
        .onHover { hovered = $0 }
        .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A choice from a short list (C2a): the value in a quiet box with a hairline and a small chevron,
/// so it reads as something to click, which turns white with a firmer border under the pointer.
/// Clicking it, or ↓, ↑ or Return while it has focus, opens `SettingsFloatingMenu` from it: a
/// frosted menu with a gliding highlight and a terracotta check on the choice in force.
///
/// Every row may carry quiet words on its trailing side (`aside`: `240 an hour` beside
/// `15 seconds`), and the menu a line under its rows (`sample`, Language's sentence in the
/// language under the pointer). Like `SettingsSegmented`, it names the pick as the menu closes,
/// not once the reload is done (`PendingChoice`). VoiceOver meets it as the system's own pop-up
/// menu (`accessibilityRepresentation`), which reads the choice in force and picks the same way.
struct SettingsMenu<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    let selection: Value
    /// Quiet words beside an option in the open menu, or nil for none.
    let aside: (Value) -> String?
    /// A line under the open menu's rows for the option highlighted, or nil for none.
    let sample: (Value) -> String?
    /// As `SettingsSegmented.pick`.
    let pick: (Value) -> Bool?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var choice = PendingChoice<Value>()
    @State private var menu: SettingsFloatingMenu?
    @State private var anchor = SettingsMenuAnchorBox()

    /// As `SettingsSegmented`'s: a `Bool` result is a save, held until `selection` agrees.
    init<Result>(
        label: String, options: [(value: Value, title: String)], selection: Value,
        aside: @escaping (Value) -> String? = { _ in nil },
        sample: @escaping (Value) -> String? = { _ in nil },
        pick: @escaping (Value) -> Result
    ) {
        self.label = label
        self.options = options
        self.selection = selection
        self.aside = aside
        self.sample = sample
        self.pick = { pick($0) as? Bool }
    }

    private var shown: Value { choice.shown(saved: selection) }

    private var current: String {
        options.first { $0.value == shown }?.title ?? ""
    }

    private var isOpen: Bool { menu != nil }

    var body: some View {
        Button {
            // A click opens it with nothing highlighted; Space on the focused box, with the
            // highlight on the choice in force, like the arrow keys below.
            open(byKeyboard: NSApp.currentEvent?.type == .keyDown)
        } label: {
            HStack(spacing: 7) {
                Text(current)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(ReaderTheme.Size.menuChevron)
                    .foregroundStyle(ReaderTheme.muted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.press), value: isOpen)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 12)
            .padding(.trailing, 9)
            .padding(.vertical, 5)
        }
        .buttonStyle(SettingsMenuBoxStyle(lit: isOpen || (hovered && isEnabled)))
        .background(SettingsMenuAnchor(box: anchor))
        .onHover { hovered = $0 }
        .onKeyPress(keys: [.downArrow, .upArrow, .return]) { _ in
            open(byKeyboard: true)
            return .handled
        }
        .fixedSize()
        .onChange(of: selection) { _, saved in choice.settle(saved: saved) }
        .onDisappear { menu?.close(animated: false) }
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Picker(label, selection: Binding(get: { shown }, set: { choose($0) })) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func open(byKeyboard: Bool) {
        guard isEnabled, menu == nil, let view = anchor.view else { return }
        let options = self.options
        menu = SettingsFloatingMenu.open(
            from: view, label: label,
            rows: options.map { SettingsFloatingMenu.Row(title: $0.title, aside: aside($0.value)) },
            samples: options.map { sample($0.value) },
            chosen: options.firstIndex { $0.value == shown },
            byKeyboard: byKeyboard,
            onPick: { row in choose(options[row].value) },
            onClose: { menu = nil })
    }

    private func choose(_ value: Value) {
        guard choice.pick(value, saved: selection) else { return }
        if pick(value) != true { choice.refused() }
    }
}

/// The value box: barely there at rest (half the field colour, a hairline), white with a firmer
/// border and a soft shadow under the pointer or while its menu is open, and a step darker
/// while held.
private struct SettingsMenuBoxStyle: ButtonStyle {
    let lit: Bool

    func makeBody(configuration: Configuration) -> some View {
        SettingsMenuBox(label: configuration.label, lit: lit, pressed: configuration.isPressed)
    }
}

private struct SettingsMenuBox<Label: View>: View {
    let label: Label
    let lit: Bool
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.field, style: .continuous)
        label
            .background(
                shape
                    .fill(pressed ? ReaderTheme.active : lit ? ReaderTheme.field : ReaderTheme.field.opacity(0.5))
                    .shadow(color: ReaderTheme.tooltipShadow.opacity(lit && !pressed ? 0.5 : 0), radius: 1, y: 1)
            )
            .overlay(shape.strokeBorder(lit || pressed ? ReaderTheme.bar : ReaderTheme.line))
            .contentShape(shape)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: lit)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: pressed)
    }
}

/// The buttons: a quiet bordered one, the terracotta primary, and a destructive one in the warn
/// colour (D2). Hover tints over `Theme.Motion.hover`; a press darkens one step past the hover,
/// dips to 0.97 and springs back on `Theme.Motion.press`, so hovering and clicking look different.
/// Under Reduce Motion the colours still crossfade and nothing scales.
struct SettingsButtonStyle: ButtonStyle {
    enum Kind { case plain, primary, danger }
    var kind: Kind = .plain

    func makeBody(configuration: Configuration) -> some View {
        SettingsButtonBody(kind: kind, label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct SettingsButtonBody<Label: View>: View {
    let kind: SettingsButtonStyle.Kind
    let label: Label
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private enum Phase { case rest, hover, press }

    private var phase: Phase {
        guard isEnabled else { return .rest }
        if isPressed { return .press }
        return hovered ? .hover : .rest
    }

    var body: some View {
        label
            .font(ReaderTheme.Size.control)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                    .fill(fill)
                    .overlay(
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                            .fill(shade.color.opacity(shade.opacity))
                    )
                    .shadow(color: .black.opacity(kind == .primary && phase == .hover ? 0.14 : 0), radius: 1.5, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).strokeBorder(border))
            .contentShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field))
            .scaleEffect(Theme.Motion.pressScale(phase == .press, reduceMotion: reduceMotion))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: isPressed)
            .onHover { hovered = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .plain: return ReaderTheme.text
        case .primary: return .white
        case .danger: return ReaderTheme.warn
        }
    }

    private var fill: Color {
        switch (kind, phase) {
        case (.primary, .press): return ReaderTheme.accentInk
        case (.primary, _): return ReaderTheme.accent
        case (.plain, .rest), (.danger, .rest): return ReaderTheme.canvas
        case (.plain, _): return ReaderTheme.rail
        case (.danger, _): return ReaderTheme.accentSoft
        }
    }

    /// The step between hover and press, laid over the fill: the palette has no colour between
    /// accent and accentInk, or past rail, so a wash of the next one makes it.
    private var shade: (color: Color, opacity: Double) {
        switch (kind, phase) {
        case (.primary, .hover): return (ReaderTheme.accentInk, 0.45)
        case (.plain, .press): return (ReaderTheme.text, 0.07)
        case (.danger, .press): return (ReaderTheme.warn, 0.12)
        default: return (.clear, 0)
        }
    }

    private var border: Color {
        switch (kind, phase) {
        case (.primary, .rest): return ReaderTheme.accent
        case (.primary, _): return .clear
        case (.plain, .rest), (.danger, .rest): return ReaderTheme.line
        case (.plain, _): return ReaderTheme.bar
        case (.danger, _): return ReaderTheme.warn.opacity(0.28)
        }
    }
}

extension ButtonStyle where Self == SettingsButtonStyle {
    static var settings: SettingsButtonStyle { SettingsButtonStyle() }
    static var settingsPrimary: SettingsButtonStyle { SettingsButtonStyle(kind: .primary) }
    static var settingsDanger: SettingsButtonStyle { SettingsButtonStyle(kind: .danger) }
}

/// A text button in the accent's ink: "Show in Finder", "Change", "Review". On hover the
/// underline draws in from the leading edge (a muted link turns text-coloured instead of ink);
/// a press fades to 0.7 and dips to 0.97. Under Reduce Motion the underline fades in and
/// nothing scales.
struct SettingsLinkStyle: ButtonStyle {
    var muted = false

    func makeBody(configuration: Configuration) -> some View {
        SettingsLinkBody(muted: muted, label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct SettingsLinkBody<Label: View>: View {
    let muted: Bool
    let label: Label
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var lit: Bool { hovered && isEnabled }

    var body: some View {
        label
            .font(ReaderTheme.Size.control)
            .lineLimit(1)
            .foregroundStyle(muted ? (lit ? ReaderTheme.text : ReaderTheme.muted) : ReaderTheme.accentInk)
            .overlay(alignment: .bottomLeading) {
                Rectangle()
                    .fill(muted ? ReaderTheme.text : ReaderTheme.accentInk)
                    .frame(height: 1)
                    .scaleEffect(x: lit || reduceMotion ? 1 : 0.001, y: 1, anchor: .leading)
                    .opacity(lit ? 1 : 0)
                    .offset(y: 1)
                    .accessibilityHidden(true)
            }
            .opacity(isPressed && isEnabled ? 0.7 : (isEnabled ? 1 : 0.5))
            .scaleEffect(Theme.Motion.pressScale(isPressed && isEnabled, reduceMotion: reduceMotion))
            .contentShape(Rectangle())
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: lit)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: isPressed)
            .onHover { hovered = $0 }
    }
}

extension ButtonStyle where Self == SettingsLinkStyle {
    static var settingsLink: SettingsLinkStyle { SettingsLinkStyle() }
    static var settingsMutedLink: SettingsLinkStyle { SettingsLinkStyle(muted: true) }
}

/// The one status token (F6): a pill with a glyph in front of its words, ✓ ok, ○ off, ● needs
/// you in the accent. Every status in the app draws this, the welcome window and the setup sheets
/// included (`StatusBadge` now draws it too), so the same fact never looks two ways.
///
/// Prefer `SettingsPill(.allowed, subject:)`: `StatusWord` holds the one set of words per kind of
/// fact. `subject` is spoken before the words ("Screen Recording: Allowed") and never shown.
///
/// When the state changes the fill and the words cross-fade over 220 ms and the new glyph scales
/// in from 0.6 on `Theme.Motion.lift`; under Reduce Motion only the crossfade is left.
struct SettingsPill: View {
    typealias Kind = StatusTone
    let text: String
    var kind: Kind = .ok
    var subject: String?
    /// For a sentence-long status (a key's verdict, an email) that has to wrap instead of being
    /// cut: the capsule becomes a rounded rectangle with the same ends on one line.
    var wraps = false
    /// A needs-you dot that breathes (B4), for a sign-in that lapsed under a provider Daytrace is
    /// still trying. Still under Reduce Motion, and on every other tone.
    var pulses = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(text: String, kind: Kind = .ok, subject: String? = nil, wraps: Bool = false, pulses: Bool = false) {
        self.text = text
        self.kind = kind
        self.subject = subject
        self.wraps = wraps
        self.pulses = pulses
    }

    init(_ word: StatusWord, subject: String? = nil, pulses: Bool = false) {
        self.init(text: word.text, kind: word.tone, subject: subject, pulses: pulses)
    }

    private var words: String { StatusTone.displayText(text) }

    var body: some View {
        HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: 4) {
            // The glyph swaps identity with the tone, so its arrival is a transition. The lift
            // spring sits on a container around it (an `.animation` on the inserted view itself
            // never reaches its own insertion), and the ZStack lets the outgoing glyph fade where
            // it was instead of standing beside the new one for the length of the spring.
            ZStack {
                glyph
                    .id(kind)
                    .transition(.asymmetric(
                        insertion: Theme.Motion.transition(
                            .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                            reduceMotion: reduceMotion
                        ),
                        removal: .opacity
                    ))
            }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: kind)
            Text(words)
                .lineLimit(wraps ? nil : 1)
                .fixedSize(horizontal: false, vertical: wraps)
                .contentTransition(.opacity)
        }
        .font(ReaderTheme.Size.small.weight(.medium))
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 2)
        .background {
            if wraps {
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.pill, style: .continuous).fill(background)
            } else {
                Capsule().fill(background)
            }
        }
        .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: kind)
        .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: words)
        // StatusBadge's spoken subject lives here now (F6), so VoiceOver keeps saying
        // "Screen Recording: Allowed"; the glyph is the colour's stand-in, not something to read.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StatusTone.spokenLabel(subject: subject, text: text))
    }

    @ViewBuilder
    private var glyph: some View {
        switch kind {
        case .ok:
            Image(systemName: "checkmark")
                .imageScale(.small)
                .fontWeight(.bold)
        case .off:
            Circle().strokeBorder(foreground, lineWidth: 1.2)
                .frame(width: 6, height: 6)
        case .need:
            Circle().fill(ReaderTheme.accent)
                .frame(width: 6, height: 6)
                .background {
                    if pulses && !reduceMotion { PillPulse() }
                }
        }
    }

    private var foreground: Color {
        switch kind {
        case .ok: return ReaderTheme.ok
        case .off: return ReaderTheme.muted
        case .need: return ReaderTheme.accentInk
        }
    }

    private var background: Color {
        switch kind {
        case .ok: return ReaderTheme.okSoft
        case .off: return ReaderTheme.rail
        case .need: return ReaderTheme.accentSoft
        }
    }
}

/// The ring that grows out of a pill's needs-you dot and fades, once every second and a half.
private struct PillPulse: View {
    @State private var out = false

    var body: some View {
        Circle()
            .fill(ReaderTheme.accent)
            .frame(width: 6, height: 6)
            .scaleEffect(out ? 2.4 : 1)
            .opacity(out ? 0 : 0.55)
            .onAppear {
                withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { out = true }
            }
            .accessibilityHidden(true)
    }
}

/// A text field on the field colour, with the prototype's corner and border.
struct SettingsFieldStyle: TextFieldStyle {
    var width: CGFloat?
    var alignment: TextAlignment = .leading

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(ReaderTheme.Size.control)
            .multilineTextAlignment(alignment)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).fill(ReaderTheme.field))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).strokeBorder(ReaderTheme.line))
    }
}

/// A value shown rather than set: the muted, tabular text beside a read-only row.
struct SettingsValueText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
            .monospacedDigit()
            .lineLimit(1)
            .textSelection(.enabled)
    }
}

/// A "Show ›" / "Hide ›" disclosure button whose chevron turns as it opens.
struct SettingsDisclosureButton: View {
    let title: String
    @Binding var isOpen: Bool
    var accessibilityName: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            // D6: the content under the button unfolds and the rows below glide, rather than
            // popping in; a crossfade under Reduce Motion. Each site marks what it reveals with
            // `.settingsReveal()`.
            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { isOpen.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.right")
                    .font(ReaderTheme.Size.small)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout), value: isOpen)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.settingsLink)
        .accessibilityLabel(accessibilityName ?? title)
        .accessibilityValue(isOpen ? String(localized: "Expanded", comment: "VoiceOver") : String(localized: "Collapsed", comment: "VoiceOver"))
    }
}

/// A boxed block of muted text under a disclosure: "What leaves this Mac", the checks' results.
struct SettingsPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.list))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).strokeBorder(ReaderTheme.line))
    }
}

/// An inline confirm on the accent wash: the question, Cancel, and the verb.
///
/// `busy` is the work the verb started still running: both buttons wait for it. `working` puts a
/// spinner in the verb's button, for work that turned out to take a moment.
struct SettingsConfirm: View {
    let question: String
    let verb: String
    var busy = false
    var working = false
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(question)
                .font(ReaderTheme.Size.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                .buttonStyle(.settings)
                .keyboardShortcut(.cancelAction)
                .disabled(busy)
            Button(action: confirm) {
                Text(verb)
                    .opacity(working ? 0 : 1)
                    .overlay {
                        // Dark, so the spinner is light on the terracotta.
                        if working { ProgressView().controlSize(.mini).environment(\.colorScheme, .dark) }
                    }
            }
            .buttonStyle(.settingsPrimary)
            .disabled(busy)
            .accessibilityLabel(verb)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.accentSoft))
        .padding(.top, 10)
        // D6: slides down from under its row, 8 pt, on the accent wash.
        .settingsReveal(from: 8)
    }
}

/// Something on a Settings page that cannot be left halfway is running: Esc waits for it.
@MainActor
enum SettingsEscapeHold {
    static var isHeld = false
}

/// A small fixed-width chip naming what kind of thing a row is: App, Site, Window title.
struct SettingsChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(ReaderTheme.Size.chip)
            .foregroundStyle(ReaderTheme.muted)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .frame(minWidth: 52)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).fill(ReaderTheme.rail))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.line))
    }
}

/// A thin meter: today's spend against the budget, the disk against its limit.
///
/// D5: it fills from empty on a spring as the page opens and springs again to a new value; past
/// `warnAbove` its fill cross-fades to warn. Under Reduce Motion it is drawn at its value, and a
/// change of colour is the plain crossfade.
struct SettingsMeter: View {
    let fraction: Double
    /// Above this share the fill turns warn: the disk past 90 % of its limit. Nil never warns.
    var warnAbove: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False for the first frame, so there is an empty track to fill from.
    @State private var shown = false

    private var clamped: Double { min(1, max(0, fraction)) }
    private var warns: Bool { warnAbove.map { fraction > $0 } ?? false }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ReaderTheme.line)
                Capsule().fill(warns ? ReaderTheme.warn : ReaderTheme.accent)
                    .frame(width: proxy.size.width * (shown ? clamped : 0))
                    .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: warns)
            }
        }
        .frame(height: 5)
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.entrance), value: shown)
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout), value: clamped)
        .onAppear {
            if reduceMotion { shown = true } else { DispatchQueue.main.async { shown = true } }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Lighting up a row a route named

/// Breathes a soft wash on the row a route asked for (`AppModel.settingsHighlight`), once, after
/// `SettingsContent` has scrolled it into view (D6): the accent wash and a thin accent line fade
/// in, the line pulses twice in the accent colour (A9: a click on a banner or a menu row lands on
/// the row that fixes it, and you can see which one), and the wash fades out. Under Reduce Motion
/// the scroll jumps and the wash shows and hides with no fade and no pulse.
struct SettingsAnchorModifier: ViewModifier {
    @ObservedObject var model: AppModel
    let anchor: SettingsAnchor
    var cornerRadius: CGFloat = ReaderTheme.Radius.card
    /// The wash and its line.
    @State private var lit = false
    /// The line at the height of a pulse.
    @State private var ring = false
    @State private var generation = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A named exception to the tokens: slow enough to be seen landing, soft enough not to read
    /// as an error. The wash starts once the scroll (`Theme.Motion.layout`) has about settled.
    private static let settle: Duration = .milliseconds(360)
    private static let washIn: Animation = .easeOut(duration: 0.18)
    /// One half of one pulse of the line: up, or down. Four of them make the 900 ms hold.
    private static let half: Double = 0.225
    /// How long the wash holds under Reduce Motion, where the line does not pulse.
    private static let hold: Duration = .milliseconds(900)
    private static let washOut: Animation = .easeInOut(duration: 0.6)

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(ReaderTheme.accentSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(ReaderTheme.accent.opacity(ring ? 0.9 : 0.35), lineWidth: 1.5))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -2)
                    .opacity(lit ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            )
            .onAppear { flashIfAsked() }
            .onChange(of: model.settingsHighlight) { _, _ in flashIfAsked() }
    }

    private func flashIfAsked() {
        guard model.settingsHighlight == anchor else { return }
        generation += 1
        let mine = generation
        let reduce = reduceMotion
        Task { @MainActor in
            try? await Task.sleep(for: reduce ? .milliseconds(80) : Self.settle)
            guard mine == generation else { return }
            withAnimation(Theme.Motion.animation(reduceMotion: reduce, Self.washIn)) {
                lit = true
                ring = true
            }
            if reduce {
                try? await Task.sleep(for: Self.hold)
            } else {
                for _ in 0..<2 {
                    try? await Task.sleep(for: .seconds(Self.half))
                    guard mine == generation else { return }
                    withAnimation(.easeInOut(duration: Self.half)) { ring = false }
                    try? await Task.sleep(for: .seconds(Self.half))
                    guard mine == generation else { return }
                    withAnimation(.easeInOut(duration: Self.half)) { ring = true }
                }
            }
            guard mine == generation else { return }
            withAnimation(Theme.Motion.animation(reduceMotion: reduce, Self.washOut)) { lit = false }
            if model.settingsHighlight == anchor { model.settingsHighlight = nil }
        }
    }
}

extension View {
    func settingsAnchor(_ anchor: SettingsAnchor, model: AppModel, cornerRadius: CGFloat = ReaderTheme.Radius.card) -> some View {
        modifier(SettingsAnchorModifier(model: model, anchor: anchor, cornerRadius: cornerRadius))
    }
}

// MARK: - Revealing and rising (D6)

extension View {
    /// What a disclosure or an inline confirm reveals: it fades in from a few points above, so it
    /// unfolds out of the row that opened it while the rows below glide down, and only fades
    /// away. Under Reduce Motion it only fades. Animate the change that inserts it: a
    /// `SettingsDisclosureButton` already does.
    func settingsReveal(from offset: CGFloat = 6) -> some View {
        modifier(SettingsRevealTransition(offset: offset))
    }
}

private struct SettingsRevealTransition: ViewModifier {
    let offset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(
            Theme.Motion.transition(
                .asymmetric(insertion: .opacity.combined(with: .offset(y: -offset)), removal: .opacity),
                reduceMotion: reduceMotion
            )
        )
    }
}

/// The order a page's groups rise in while it opens (D6). `SettingsContent` makes one per page
/// and hands it down; each `SettingsGroup` that appears while the page is opening takes the next
/// place, and one that appears later (a group a switch reveals) is simply there.
@MainActor
final class SettingsEntrance {
    private let opened = Date()
    private var taken = 0

    /// The first few tenths of a second of the page.
    var isOpening: Bool { Date().timeIntervalSince(opened) < 0.3 }

    /// This group's delay: 30 ms a place after the outgoing page's fade, the fifth and later
    /// together.
    func nextDelay() -> Double {
        defer { taken += 1 }
        return SettingsEntrance.outgoingFade + Double(min(taken, 4)) * 0.03
    }

    /// How long the page you leave takes to fade out, and the incoming page's own fade.
    static let outgoingFade = 0.12
    static let incomingFade = 0.22
}

private struct SettingsEntranceKey: EnvironmentKey {
    static let defaultValue: SettingsEntrance? = nil
}

extension EnvironmentValues {
    var settingsEntrance: SettingsEntrance? {
        get { self[SettingsEntranceKey.self] }
        set { self[SettingsEntranceKey.self] = newValue }
    }
}

/// A group rising 6 pt into place as its page opens, in its turn. Nothing under Reduce Motion,
/// where the page's crossfade is the whole change.
private struct SettingsRise: ViewModifier {
    @Environment(\.settingsEntrance) private var entrance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var risen = false

    func body(content: Content) -> some View {
        let waiting = !risen && !reduceMotion && (entrance?.isOpening ?? false)
        content
            .opacity(waiting ? 0 : 1)
            .offset(y: waiting ? 6 : 0)
            .onAppear {
                guard !risen else { return }
                guard let entrance, entrance.isOpening, !reduceMotion else {
                    risen = true
                    return
                }
                withAnimation(Theme.Motion.entrance.delay(entrance.nextDelay())) { risen = true }
            }
    }
}

// MARK: - Saved (D7)

/// A small ok-green check in a soft circle: springs in from 60 %, holds, and fades, each time
/// the row titled `title` is saved. Under Reduce Motion it only fades in and out. VoiceOver
/// hears "Saved" from `AppModel.settingsSaved` instead.
private struct SettingsSavedCheck: View {
    let title: String
    @Environment(\.settingsSaved) private var saved
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// Full size; back to 60 % only once it has faded, so it fades out without shrinking.
    @State private var grown = false
    @State private var generation = 0

    /// A named exception to the tokens: the one spring here that is meant to bounce a little.
    private static let pop: Animation = .spring(response: 0.25, dampingFraction: 0.6)
    private static let hold: Duration = .milliseconds(1150)
    private static let fade: Animation = .easeOut(duration: 0.25)

    var body: some View {
        Image(systemName: "checkmark")
            .font(ReaderTheme.Size.chip.weight(.bold))
            .foregroundStyle(ReaderTheme.ok)
            .frame(width: 18, height: 18)
            .background(Circle().fill(ReaderTheme.okSoft))
            .scaleEffect(grown || reduceMotion ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: saved) { _, saved in
                guard let saved, saved.label == title else { return }
                generation += 1
                let mine = generation
                withAnimation(reduceMotion ? Theme.Motion.crossfade : Self.pop) {
                    shown = true
                    grown = true
                }
                Task { @MainActor in
                    try? await Task.sleep(for: Self.hold)
                    guard mine == generation else { return }
                    withAnimation(reduceMotion ? Theme.Motion.crossfade : Self.fade) {
                        shown = false
                    } completion: {
                        if mine == generation { grown = false }
                    }
                }
            }
    }
}
