import AppKit
import SwiftUI
import WorklensCore

/// The pieces every Settings → Connections row is built from (B4): one pill, one fact, at most one
/// visible button, and a ⋯ menu with Disconnect last. A row that asks before it disconnects, or
/// that opens a field under itself, grows downward inside one `ConnectionRowStack`.

/// The ⋯ menu at a row's trailing edge. What a row does besides its one visible button lives
/// here, so the row stays one glance wide; Disconnect is always the last item, under a divider.
struct ConnectionMoreMenu<Content: View>: View {
    let name: String
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(ReaderTheme.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.format("More for %@", name))
    }
}

/// A row and whatever opens under it (an inline confirm, a key field), with the hairline drawn
/// once under both, and a soft wash while the pointer is over the row.
struct ConnectionRowStack<Row: View, Tail: View>: View {
    @ViewBuilder var row: Row
    @ViewBuilder var tail: Tail
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.connectionRowLifted) private var lifted

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row.environment(\.settingsRowLine, false)
            tail
        }
        .padding(.bottom, 1)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field, style: .continuous)
                    .fill(ReaderTheme.list)
                    .opacity(hovered && lifted == nil ? 1 : 0)
                    .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
                // Held for a drag (B1): the row lifts off the page onto a card of its own, the
                // shadow only while it is in the air, not while it settles.
                if let lifted {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel, style: .continuous)
                        .fill(ReaderTheme.surface)
                        .shadow(color: .black.opacity(lifted == .raised ? 0.11 : 0), radius: 10, y: 8)
                        .shadow(color: .black.opacity(lifted == .raised ? 0.06 : 0), radius: 1.5, y: 1)
                }
            }
            .padding(.horizontal, -8)
        }
        .overlay(alignment: .bottom) { SettingsHairline().opacity(lifted == nil ? 1 : 0) }
        .onHover { hovered = $0 }
    }
}

/// A row held for a drag (B1): `raised` while it follows the pointer, `settling` while it springs
/// into its new place. `nil` for every row lying on the page.
enum ConnectionRowLift: Equatable {
    case raised, settling
}

private struct ConnectionRowLiftedKey: EnvironmentKey {
    static let defaultValue: ConnectionRowLift? = nil
}

extension EnvironmentValues {
    var connectionRowLifted: ConnectionRowLift? {
        get { self[ConnectionRowLiftedKey.self] }
        set { self[ConnectionRowLiftedKey.self] = newValue }
    }
}

extension ConnectionRowStack where Tail == EmptyView {
    init(@ViewBuilder row: () -> Row) {
        self.init(row: row, tail: { EmptyView() })
    }
}

/// How a strip opens under a row and closes again: it grows down from the row on the layout
/// spring, or only fades under Reduce Motion.
extension AnyTransition {
    static func connectionReveal(reduceMotion: Bool) -> AnyTransition {
        Theme.Motion.transition(.move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion)
    }
}

/// The inline confirm for a Disconnect that cannot be undone (B4): forgetting a key, revoking a
/// sign-in, taking Daytrace out of Claude Desktop. Drawn under the row it belongs to.
struct ConnectionConfirmStrip: View {
    let question: String
    let cancel: () -> Void
    let confirm: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsConfirm(
            question: question,
            verb: String(localized: "Disconnect", comment: "Button"),
            cancel: cancel,
            confirm: confirm
        )
        .padding(.bottom, 12)
        .transition(.connectionReveal(reduceMotion: reduceMotion))
    }
}

// MARK: - A disabled control that says why

/// A real AppKit tooltip over a disabled control. SwiftUI's `.help` on a disabled `Button` never
/// shows on macOS, because the disabled view takes no hover; this transparent view sits on top
/// of it and does, so pointing at the greyed button still answers "why not".
private struct ToolTipArea: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.toolTip = text
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.toolTip = text
    }
}

extension View {
    /// `.disabled(disabled)`, and while it is, the reason as a tooltip that works on the
    /// disabled control and as the hint VoiceOver reads (copy.md: a disabled item carries its
    /// reason).
    func disabled(_ disabled: Bool, because reason: String) -> some View {
        self
            .disabled(disabled)
            .overlay {
                if disabled { ToolTipArea(text: reason) }
            }
            .accessibilityHint(disabled ? reason : "")
    }
}

// MARK: - Buttons that answer in place

/// A button's words with a spinner standing in for them while `busy` (B6, B8): the button keeps
/// its size, so nothing beside it moves, and the spinner sits where you pressed.
struct BusyButtonLabel: View {
    let title: String
    let busy: Bool

    var body: some View {
        ZStack {
            Text(title).opacity(busy ? 0 : 1)
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .frame(height: 0)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.crossfade, value: busy)
        .accessibilityLabel(title)
        .accessibilityValue(busy ? String(localized: "Working", comment: "VoiceOver") : "")
    }
}

/// Copy: the value goes on the clipboard and the label turns into a check and "Copied", then
/// settles back after 2 s (B8, D4), so a second copy can say so too. The button keeps the width of
/// its longer label.
struct ConnectionCopyButton: View {
    let title: String
    let value: String
    var primary = false
    /// Told after each copy, for a sheet that counts a copied prompt as a step taken (B2).
    var onCopy: (() -> Void)?
    @State private var copied = false
    @State private var reset: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long "Copied" stays, in seconds: the one length every copy button shares (D4).
    static let dwell = MotionToken.copiedDwell

    var body: some View {
        Button(action: copy) {
            ZStack {
                Text(title).opacity(copied ? 0 : 1)
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                        .fontWeight(.bold)
                        .scaleEffect(copied || reduceMotion ? 1 : MotionToken.statusGlyphFrom)
                    Text(String(localized: "Copied", comment: "Button"))
                }
                .opacity(copied ? 1 : 0)
            }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: copied)
        }
        .buttonStyle(SettingsButtonStyle(kind: primary ? .primary : .plain))
        .accessibilityLabel(copied ? String(localized: "Copied", comment: "Button") : title)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = true
        onCopy?()
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: String(localized: "Copied", comment: "Button")]
        )
        reset?.cancel()
        reset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.dwell))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

// MARK: - A field that says no

/// A short side-to-side shake for a field whose value was refused (B3): one and a half swings
/// that end where they began. Animate `travel` up by 1 per refusal; leave it alone under Reduce
/// Motion, where the sentence under the field is the whole answer.
struct ShakeEffect: GeometryEffect {
    var travel: CGFloat

    /// How far each swing goes, in points.
    static let reach: CGFloat = 6
    /// How long one shake lasts, in seconds.
    static let duration = 0.36

    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: Self.reach * sin(travel * .pi * 3), y: 0))
    }
}

// MARK: - Busy beside a pill

/// A check running under a status that does not change (D4): a small spinner just ahead of the
/// pill, in the gap the row always keeps between its words and its controls, so neither the pill
/// nor the words beside it move when it comes and goes.
private struct PillSpinner: ViewModifier {
    let busy: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 12, height: 12)
                        .offset(x: -16)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: busy)
    }
}

extension View {
    func pillSpinner(_ busy: Bool) -> some View { modifier(PillSpinner(busy: busy)) }
}
