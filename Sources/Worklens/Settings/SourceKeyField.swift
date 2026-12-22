import AppKit
import SwiftUI
import WorklensCore

/// A source's key pasted straight into its row (B3), the way Gemini's is: the one-line
/// requirement, a field that checks the key's shape as you type, and one button that asks the
/// source, shows a check when it says yes, saves the key and folds the row closed. A key the
/// source would never take shakes the field and says why, and nothing is sent or saved.
///
/// Only Granola has one (`IntegrationKeyEntry.field(for:)`); a key set outside Daytrace keeps the
/// sheet, which explains the lock.
struct SourceKeyField: View {
    @ObservedObject var model: AppModel
    @ObservedObject var integrations: IntegrationsModel
    let source: ContextSource
    let field: IntegrationField
    /// Replacing a key that is already saved: the button says Save rather than Connect.
    let replacing: Bool
    /// Folds the row closed; the row owns the animation.
    let close: () -> Void

    @State private var typed = ""
    /// What the source said, or why the key was not sent, in place of the live hint until you
    /// type again.
    @State private var caption: AccountCaption?
    @State private var busy = false
    @State private var done = false
    @State private var shakes: CGFloat = 0
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { IntegrationKeyEntry.name(source) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let requirement = IntegrationSetup.requirement(for: source) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(requirement)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openHelp(.integrations) }
                        .buttonStyle(.settingsLink)
                }
            }
            HStack(spacing: 8) {
                SecureField(field.prompt, text: $typed)
                    .textFieldStyle(SettingsFieldStyle())
                    .focused($focused)
                    .onSubmit(connect)
                    .onExitCommand(perform: cancel)
                    .disabled(busy || done)
                    .accessibilityLabel(L10n.format("%@ key", name))
                Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                    .buttonStyle(.settings)
                    .disabled(busy || done)
                Button(action: connect) { connectLabel }
                    .buttonStyle(.settingsPrimary)
                    .disabled(busy || done)
            }
            .modifier(ShakeEffect(travel: shakes))
            let hint = caption ?? IntegrationKeyEntry.liveHint(typed, for: source)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: hint.level.hintSymbol).imageScale(.small)
                Text(hint.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(ReaderTheme.Size.small)
            .foregroundStyle(hint.level.hintColor)
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: hint)
        }
        .padding(.leading, 42)
        .padding(.bottom, 14)
        // The field gives up the caret while the source is asked, so Esc is answered here: not yet.
        .settingsEscapeLayer(close: cancel)
        .onAppear { takeCaret() }
        .pointerBackAfterTyping()
        .onChange(of: typed) { _, _ in caption = nil }
    }

    /// Connect, a spinner while the source answers, then a check for a moment before the row
    /// folds. The button keeps its width through all three.
    private var connectLabel: some View {
        let title = replacing
            ? String(localized: "Save", comment: "Button")
            : String(localized: "Connect", comment: "Button")
        return ZStack {
            BusyButtonLabel(title: title, busy: busy).opacity(done ? 0 : 1)
            if done {
                Image(systemName: "checkmark")
                    .fontWeight(.bold)
                    .transition(Theme.Motion.transition(
                        .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity), reduceMotion: reduceMotion
                    ))
                    .accessibilityLabel(String(localized: "Connected", comment: "Pill"))
            }
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: done)
    }

    /// On the next turn: the field is not there yet when the row opens, and still disabled when an
    /// answer lands, and a caret set then is lost.
    private func takeCaret() {
        DispatchQueue.main.async { focused = true }
    }

    private func cancel() {
        guard !busy, !done else { return }
        typed = ""
        caption = nil
        close()
    }

    private func refuse(_ sentence: String, level: StatusLevel = .attention) {
        caption = AccountCaption(sentence, level)
        takeCaret()
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: sentence]
        )
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: ShakeEffect.duration)) { shakes += 1 }
    }

    /// Ask the source first and save only what it took, so a refused key never lands in the
    /// settings. The typed value is dropped the moment it is written.
    private func connect() {
        guard !busy, !done else { return }
        if let refusal = IntegrationKeyEntry.refusal(typed, for: source) {
            refuse(refusal)
            return
        }
        let value = IntegrationSetup.normalize(typed)
        busy = true
        caption = nil
        Task {
            let answer = await model.testIntegration(source, credential: value)
            switch answer {
            case .ok:
                do {
                    try model.applySetting(field.key, value)
                } catch {
                    busy = false
                    refuse("\(error)", level: .problem)
                    return
                }
                typed = ""
                busy = false
                done = true
                NSAccessibility.post(
                    element: NSApp as Any, notification: .announcementRequested,
                    userInfo: [.announcement: L10n.format("%@ key saved and verified", name)]
                )
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.5))
                close()
                await integrations.syncNow(source)
            case let .refused(line):
                busy = false
                refuse(line)
            case let .failed(line):
                busy = false
                refuse(line, level: .problem)
            }
        }
    }
}

extension StatusLevel {
    /// The glyph in front of a line under a key field: a check, a warning, or an i.
    var hintSymbol: String {
        switch self {
        case .ok: return "checkmark"
        case .attention, .problem: return "exclamationmark.triangle"
        case .neutral, .muted: return "info.circle"
        }
    }

    /// That line's colour.
    var hintColor: Color {
        switch self {
        case .ok: return ReaderTheme.ok
        case .attention, .problem: return ReaderTheme.warn
        case .neutral, .muted: return ReaderTheme.muted
        }
    }
}
