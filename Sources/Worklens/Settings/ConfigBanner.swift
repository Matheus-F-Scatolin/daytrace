import SwiftUI
import WorklensCore

/// The one notice every Settings section shows while the configuration or the data folder is
/// broken (#126; restyled for A11).
///
/// Injected once, above the section, rather than pasted into each page — seven copies of a
/// warning is seven places for it to go stale. It exists because of a specific lie: when a load
/// fails the app falls back to `Config.defaults()`, and every page then renders those defaults
/// in the user's own controls as if they were their values. So it says what is wrong, which file
/// it is in, and — while an error stands — that the pages below are showing built-in defaults.
///
/// A11: an ivory card on the accent wash with a warn glyph and one sentence, one primary button
/// that fixes it, and the path and the raw error behind **Details**. A storage fault leads to a
/// folder picker (`AppModel.chooseDataFolder`) instead of to a file to edit by hand. The card
/// slides down into place and folds away once the fault clears; under Reduce Motion it fades.
///
/// Advisory warnings (an unknown key, a model id that is in no price table) get the quieter
/// treatment: info lines on the same card, no glyph, no claim that anything is overridden.
struct ConfigBanner: View {
    @ObservedObject var model: AppModel
    @State private var detailsShown = false
    @State private var problem: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether the card is up; `SettingsContent` animates on it, so the card slides in and the
    /// page below moves with it.
    static func isShown(_ state: MenuState) -> Bool {
        state.storageError != nil || state.configError != nil || !state.configWarnings.isEmpty
    }

    var body: some View {
        // No wrapper: with nothing to say, the column gets no empty view and no spacing.
        if Self.isShown(model.state) {
            card
                .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: detailsShown)
                .transition(Theme.Motion.transition(
                    .opacity.combined(with: .offset(y: -8)), reduceMotion: reduceMotion))
                .onDisappear {
                    problem = nil
                    detailsShown = false
                }
        }
    }

    private var card: some View {
        let state = model.state
        let storage = state.storageError
        let error = state.configError
        let isFault = storage != nil || error != nil
        return VStack(alignment: .leading, spacing: 8) {
            if isFault {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: storage != nil
                        ? "externaldrive.trianglebadge.exclamationmark" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ReaderTheme.warn)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(storage != nil ? DataFolderChange.faultTitle : (error ?? ""))
                            .font(ReaderTheme.Size.rowTitle)
                            .foregroundStyle(ReaderTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(storage != nil
                            ? DataFolderChange.faultDetail
                            : String(localized: "Until this is fixed the tabs below are showing Daytrace's built-in defaults, not your values.", comment: "Label"))
                            .font(ReaderTheme.Size.rowDetail)
                            .foregroundStyle(ReaderTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                buttons(storage: storage != nil, error: error != nil)
                    .padding(.leading, 26)
                if let problem {
                    Text(problem)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 26)
                }
                if detailsShown {
                    details(storage: storage, error: error)
                        .padding(.leading, 26)
                        .transition(Theme.Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
                }
            }
            ForEach(state.configWarnings, id: \.self) { warning in
                Label(warning, systemImage: "info.circle")
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel)
                .fill(isFault ? ReaderTheme.accentSoft : ReaderTheme.list)
        )
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).strokeBorder(ReaderTheme.line))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func buttons(storage: Bool, error: Bool) -> some View {
        HStack(spacing: 10) {
            if storage {
                Button(DataFolderChange.chooseFolder) {
                    Task { problem = await model.chooseDataFolder() }
                }
                .buttonStyle(.settingsPrimary)
                .disabled(model.dataFolderLock != nil)
                Button(String(localized: "Try again", comment: "Button")) { model.reloadConfig() }
                    .buttonStyle(.settings)
            } else if error {
                Button(String(localized: "Open file", comment: "Button")) { model.openEnvFile() }
                    .buttonStyle(.settingsPrimary)
                Button(String(localized: "Reload", comment: "Button")) { model.reloadConfig() }
                    .buttonStyle(.settings)
                Button(String(localized: "Use defaults for these keys", comment: "Button")) { model.startOnDefaults() }
                    .buttonStyle(.settings)
            }
            Button(detailsShown
                ? String(localized: "Hide details", comment: "Button")
                : String(localized: "Details", comment: "Button")) { detailsShown.toggle() }
                .buttonStyle(.settingsMutedLink)
        }
    }

    /// The raw text: the storage error with its path, or the config error's lines and the file.
    /// Selectable, so it can be pasted into an issue.
    private func details(storage: String?, error: String?) -> some View {
        let state = model.state
        return VStack(alignment: .leading, spacing: 4) {
            if let storage {
                Text(storage)
                if let lock = model.dataFolderLock { Text(lock) }
            } else if error != nil {
                ForEach(state.configErrorDetails, id: \.self) { Text($0) }
                if let path = state.configErrorFile {
                    Text(path).monospaced()
                }
            }
        }
        .font(ReaderTheme.Size.rowDetail)
        .foregroundStyle(ReaderTheme.muted)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}
