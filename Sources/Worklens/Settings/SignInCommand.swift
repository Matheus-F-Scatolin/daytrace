import AppKit
import SwiftUI
import WorklensCore

/// The sign-in command for a plan, shared by the connect panel and the welcome window's tile
/// (UX 40). Clicking the command copies it alone, for whoever uses another terminal; the button
/// copies it and opens Terminal. Daytrace never runs it.
///
/// `copied` turns true on the first copy and stays: the waiting line unfolds on it, and it is
/// what lets a finished sign-in connect without another press (`SignInHandoff`).
struct SignInCommand<Trailing: View>: View {
    enum Layout {
        /// The connect panel: the hint beside the command, the button on a row of its own with
        /// `trailing` at its end.
        case panel
        /// The welcome tile: the button beside the command, the hint under both.
        case tile
    }

    @ObservedObject var model: AppModel
    let command: String
    let layout: Layout
    @Binding var copied: Bool
    @ViewBuilder var trailing: () -> Trailing
    /// The command alone was just copied, for two seconds.
    @State private var justCopied = false
    @State private var reset: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch layout {
            case .panel:
                HStack(spacing: 8) {
                    SignInCommandChip(command: command, action: copyAlone)
                    hint
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    openButton.buttonStyle(.settingsPrimary)
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.top, 10)
            case .tile:
                HStack(spacing: Theme.Space.row) {
                    SignInCommandChip(command: command, action: copyAlone)
                    openButton.buttonStyle(.settings)
                    Spacer(minLength: 0)
                    trailing()
                }
                hint.padding(.top, Theme.Space.row)
            }
            if copied {
                HStack(spacing: 7) {
                    SetupBreathingDot(color: ReaderTheme.accent)
                    Text(SetupSummaryChoice.waitingInTerminal)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                }
                .padding(.top, 10)
                .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: copied)
        .onDisappear { reset?.cancel() }
    }

    private var openButton: some View {
        Button(SignInHandoff.copyAndOpenLabel) {
            model.copySignInCommand(command)
            copied = true
            model.openTerminal()
        }
        .accessibilityHint(command)
    }

    private var hint: some View {
        Text(justCopied ? SignInHandoff.copiedHint : SignInHandoff.pasteHint)
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.muted)
            .lineLimit(1)
            .contentTransition(.opacity)
            .animation(Theme.Motion.crossfade, value: justCopied)
    }

    private func copyAlone() {
        model.copySignInCommand(command)
        copied = true
        justCopied = true
        model.settingsAnnounce(SignInHandoff.copiedHint)
        reset?.cancel()
        reset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(MotionToken.copiedDwell))
            guard !Task.isCancelled else { return }
            justCopied = false
        }
    }
}

/// The command as something to press: it darkens a little under the pointer.
private struct SignInCommandChip: View {
    let command: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(command)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(ReaderTheme.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip, style: .continuous)
                        .fill(hovered ? ReaderTheme.line : ReaderTheme.rail)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
        .help(String(localized: "Copy", comment: "Button"))
        .accessibilityLabel(String(localized: "Copy", comment: "Button"))
        .accessibilityValue(command)
    }
}
