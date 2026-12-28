import SwiftUI
import WorklensCore

/// #286: one API key's row as the welcome window draws it (`SetupPages`). Settings draws its own
/// in Connections; the welcome window is outside #286, so this view stays for it alone.
///
/// One credential: what it is for, what is set, and the three things you can do about it.
///
/// Two layouts, one sequence. Settings draws it as a `LabeledContent` row inside a grouped
/// `Form`; the welcome window's keys page (#232) draws the same controls under a heading of its
/// own, with no label column and no form chrome. Paste → Save → Verify is untouched between them
/// on purpose: it is one seam, and #232 was asked to restyle it rather than redesign it.
struct AccountRowView: View {
    /// Where this row is being drawn.
    enum Layout {
        /// Settings → Models & budget: a label column, a value column.
        case settingsRow
        /// The welcome window: the card above already names the key and says what it is for, so
        /// the row is the controls alone.
        case setupPage
    }

    @ObservedObject var model: AppModel
    let row: AccountRow
    var layout: Layout = .settingsRow
    /// G3: told each time the key's verdict changes (nil when there is none), so the welcome
    /// window's Gemini tile and footer can follow a refusal.
    var onVerdict: ((KeyVerdict?) -> Void)?

    @State private var typed = ""
    @State private var editing = false
    @State private var caption: String?
    @State private var captionLevel: StatusLevel = .attention
    @State private var verifying = false
    @State private var verdict: AccountVerification?
    /// G3: bumped by a refusal on the welcome window, which shakes the field once.
    @State private var refusals = 0
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The key field keeps a width — a masked key is not text that can wrap — so it is the one
    /// number here, and it grows with the reader's text size (#133).
    @ScaledMetric(relativeTo: .body) private var fieldWidth = Theme.Layout.field

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            switch layout {
            case .settingsRow:
                LabeledContent { controls } label: { label }
            case .setupPage:
                controls
            }
            if let note = row.sourceNote {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let caption {
                SettingsNote(text: caption, level: captionLevel)
            }
        }
        // A key typed in one row must not leave the other row claiming yesterday's answer.
        .onChange(of: row.masked) { _, _ in verdict = nil }
        .onChange(of: verdict?.verdict) { _, answer in onVerdict?(answer) }
        // G3: on the welcome window a key not set yet opens straight to the field, so the whole
        // step is one paste. Settings keeps its Set… button.
        .onAppear {
            guard layout == .setupPage, !row.isSet, !editing else { return }
            editing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }

    private var onSetupPage: Bool { layout == .setupPage }

    /// The field's placeholder: the welcome window names the key, since its tile is all around it.
    private var placeholder: String {
        onSetupPage && row.provider == .gemini
            ? SetupSummaryChoice.pasteGeminiKey
            : String(localized: "Paste your key", comment: "Field")
    }

    /// A refused key on the welcome window: the field's border turns the warning colour.
    private var refused: Bool {
        guard onSetupPage, case .rejected? = verdict?.verdict else { return false }
        return true
    }

    /// What this key is and what it is for. The label column in Settings; the card's own heading
    /// says it on the welcome window, which is why that layout leaves this out.
    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
            Text(row.purpose).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Paste, Save, Verify — the same three in both layouts.
    @ViewBuilder
    private var controls: some View {
        Group {
            if editing {
                HStack(alignment: .firstTextBaseline) {
                    // `SecureField`, never a `TextField` with a reveal toggle: paste works,
                    // the value is never drawn, and the field is cleared the moment it is
                    // submitted.
                    SecureField(placeholder, text: $typed)
                        .labelsHidden()
                        .frame(width: fieldWidth)
                        .overlay {
                            if refused {
                                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                                    .strokeBorder(Theme.Colors.status(.attention), lineWidth: 1.5)
                                    .allowsHitTesting(false)
                            }
                        }
                        .keyframeAnimator(initialValue: CGFloat(0), trigger: refusals) { field, x in
                            field.offset(x: x)
                        } keyframes: { _ in
                            // Under Reduce Motion the track stays at rest: the border and the
                            // reason say it without the shake.
                            let shake: CGFloat = reduceMotion ? 0 : 1
                            KeyframeTrack {
                                LinearKeyframe(-4 * shake, duration: 0.08)
                                LinearKeyframe(4 * shake, duration: 0.08)
                                LinearKeyframe(-2 * shake, duration: 0.08)
                                LinearKeyframe(0, duration: 0.08)
                            }
                        }
                        .focused($focused)
                        .onSubmit(submit)
                        .pointerBackAfterTyping()
                        // #246: one field, one step. A whole key arriving in one change is a
                        // paste or a ⌘V, and it saves and asks the provider without a second
                        // button — the two-step that left a saved, unverified, wrong key.
                        .onChange(of: typed) { old, new in
                            guard Accounts.looksPasted(from: old, to: new) else { return }
                            submit()
                        }
                    Button(String(localized: "Save", comment: "Button"), action: submit)
                    // On the welcome window an unset key has nothing to go back to.
                    if !onSetupPage || row.isSet {
                        Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                    }
                }
            } else {
                ControlsRow(alignment: .firstTextBaseline, controlSpacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        if onSetupPage, verdict?.verdict == .accepted {
                            // G3: the key works: a check that settles in beside it.
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.Colors.status(.ok))
                                .transition(Theme.Motion.transition(
                                    .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                                    reduceMotion: reduceMotion))
                                .accessibilityHidden(true)
                        }
                        Text(row.masked)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(row.isSet ? .primary : .secondary)
                            // G3: on the welcome window a thin bar runs under the key while the
                            // provider is asked, in place of the spinner beside it.
                            .overlay(alignment: .bottom) {
                                if onSetupPage, verifying {
                                    SetupIndeterminateBar().offset(y: 4)
                                }
                            }
                        // #246: the spinner stands where the field was while the provider is being
                        // asked, so the one action the user took is visibly still running.
                        if verifying, !onSetupPage { ProgressView().controlSize(.small) }
                        StatusBadge(level: badge, text: statusText, subject: row.label)
                    }
                } controls: {
                    if row.isEditable {
                        Button(row.isSet ? "Change\u{2026}" : "Set\u{2026}") { beginEditing() }
                    }
                    if row.isStored {
                        Button(String(localized: "Remove", comment: "Button"), action: remove)
                    }
                    // #246: a key pasted here has already been verified as it was pasted. This
                    // button is for a key that came from `.env` or the environment, where there
                    // was no paste to hook onto — and for a key whose answer was not an
                    // acceptance, so a network problem is not a dead end.
                    if row.offersVerify || offersRetry {
                        Button(verifying ? "Verifying\u{2026}" : "Verify") { verify() }
                            .disabled(verifying)
                    }
                }
            }
        }
    }

    // MARK: Status

    private var badge: StatusBadge.Level {
        switch verdict?.status ?? row.status {
        case .ok: return .good
        case .problem: return .bad
        default: return .unknown
        }
    }

    /// Whether to offer the provider a second chance on a key that was pasted here.
    ///
    /// #246 verifies a pasted key once and hides the button afterwards, which is right for an
    /// acceptance and wrong for the other three outcomes: a refusal or a network problem would
    /// otherwise leave re-pasting the key as the only way to ask again.
    private var offersRetry: Bool {
        guard row.isSet, let verdict else { return false }
        return verdict.verdict != .accepted
    }

    private var statusText: String {
        verdict.map { "\(row.statusText): \($0.line)" } ?? row.statusText
    }

    // MARK: Acting

    private func beginEditing() {
        typed = ""
        caption = nil
        editing = true
        takeCaret()
    }

    /// On the next turn, once the field is there: a caret set while it is being put in is lost.
    private func takeCaret() {
        DispatchQueue.main.async { focused = true }
    }

    private func cancel() {
        typed = ""
        editing = false
        caption = nil
    }

    /// One paste, one step (#246): save, say what the shape looks like, and ask the provider —
    /// in the order `Accounts.entry` puts them in, which is where that sequence is tested.
    private func submit() {
        let entry = Accounts.entry(typed, for: row.provider)
        guard let value = entry.key else {
            // Nothing saveable. The field stays open on what was typed, with the reason.
            show(entry.caption)
            return
        }
        do {
            try model.setCredential(row.provider, value)
            // The typed value goes as soon as it has been written, so nothing holds a key in
            // memory for longer than the save takes.
            typed = ""
            editing = false
            verdict = nil
            show(entry.caption)
            if entry.verifies { verify(keeping: entry.caption) }
        } catch {
            caption = "\(error)"
            captionLevel = .problem
        }
    }

    /// Draws one sentence under the row, or clears the last one.
    private func show(_ note: AccountCaption?) {
        caption = note?.text
        captionLevel = note?.level ?? .attention
    }

    private func remove() {
        do {
            try model.clearCredential(row.provider)
            verdict = nil
            caption = nil
        } catch {
            caption = "\(error)"
            captionLevel = .problem
        }
    }

    /// Asks the provider, keeping `note` under the row while the call is out.
    ///
    /// #246: the shape warning and the provider call are one action, so clearing the caption
    /// here would erase the warning in the same SwiftUI update that wrote it and the user would
    /// never see it. The verdict replaces it when it lands instead.
    private func verify(keeping note: AccountCaption? = nil) {
        verifying = true
        show(note)
        Task {
            let answer = await model.verifyCredential(row.provider)
            withAnimation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)) {
                verifying = false
                verdict = answer
            }
            guard let answer else { return }
            // #246: the sentence per outcome is `Accounts.verdict`, so the four of them are a
            // tested value rather than four branches of a view.
            show(Accounts.verdict(answer))
            // G3: on the welcome window a refused key opens the field again, shaken once, with
            // the reason under it, so the next paste is the next step.
            if onSetupPage, case .rejected = answer.verdict {
                typed = ""
                editing = true
                refusals += 1
                takeCaret()
            }
        }
    }
}

/// G3: a thin bar that runs along the bottom of the key while the provider is being asked, in
/// place of a spinner. Under Reduce Motion it is a still line at half strength.
struct SetupIndeterminateBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var running = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(ReaderTheme.accent)
                    .frame(width: reduceMotion ? width : width * 0.35)
                    .opacity(reduceMotion ? 0.5 : 1)
                    .offset(x: reduceMotion ? 0 : (running ? width : -width * 0.35))
            }
            .clipShape(Capsule())
        }
        .frame(height: 2)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { running = true }
        }
        .accessibilityHidden(true)
    }
}
