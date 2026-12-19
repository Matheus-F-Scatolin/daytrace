import SwiftUI
import WorklensCore

/// Settings → Projects → What changed (#52): every change to the project list, newest first, in
/// plain words (`CatalogChangeLines`), who made it (you, Daytrace, the curator, an agent by its
/// name, the move to groups) and when, each with Undo while it can be undone.
///
/// Nothing here badges or nags: the list is there for whoever scrolls to it. A refused Undo says
/// why under its line, in the editor's reason put in plain words (`ProjectsCopy`).
struct ProjectsChangesList: View {
    @ObservedObject var model: AppModel
    @Binding var revision: Int
    @State private var lines: [CatalogChangeLine] = []
    /// More lines than `shown` exist in the log.
    @State private var hasMore = false
    @State private var shown = Self.page
    /// The line whose Undo was refused, and why.
    @State private var refusal: (id: Int64, sentence: String)?
    @State private var shakes: [Int64: Int] = [:]
    @State private var loadFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let page = 20

    var body: some View {
        SettingsGroup(
            String(localized: "What changed", comment: "Settings group"),
            note: String(localized: "Every change to your projects, newest first, and who made it.", comment: "Settings note")
        ) {
            if model.catalogEditor == nil {
                emptyLine(String(localized: "Daytrace has not finished starting up.", comment: "Label"))
            } else if loadFailed {
                emptyLine(String(localized: "Daytrace could not read the list of changes.", comment: "Label"))
            } else if lines.isEmpty {
                emptyLine(String(localized: "Nothing has changed yet.", comment: "Label"))
            }
            ForEach(lines) { line in
                row(line)
                    .transition(Theme.Motion.transition(.opacity, reduceMotion: reduceMotion))
            }
            if hasMore {
                Button(String(localized: "Show older changes", comment: "Button")) {
                    shown += Self.page * 2
                    reload()
                }
                .buttonStyle(.settings)
                .padding(.top, 12)
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: lines)
        .onAppear(perform: reload)
        .onChange(of: revision) { _, _ in reload() }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.muted)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private func row(_ line: CatalogChangeLine) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.sentence)
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(line.undone ? ReaderTheme.muted : ReaderTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(CatalogChangeLines.detail(line, now: Date()))
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                }
                .accessibilityElement(children: .combine)
                .settingsShake(shakes[line.id] ?? 0, reduceMotion: reduceMotion)
                Spacer(minLength: 0)
                if line.undone {
                    SettingsValueText(String(localized: "Undone", comment: "Label"))
                } else if line.canUndo {
                    Button(String(localized: "Undo", comment: "Button")) { undo(line) }
                        .buttonStyle(.settings)
                        .accessibilityLabel(L10n.format("Undo: %@", line.sentence))
                }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            if let refusal, refusal.id == line.id {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(ReaderTheme.warn)
                        .font(ReaderTheme.Size.small)
                        .accessibilityHidden(true)
                    Text(refusal.sentence)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(String(localized: "Dismiss", comment: "Button")) { self.refusal = nil }
                        .buttonStyle(.settingsMutedLink)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.accentSoft))
                .padding(.bottom, 10)
                .transition(Theme.Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
            }
        }
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private func undo(_ line: CatalogChangeLine) {
        guard let editor = model.catalogEditor else { return }
        do {
            try editor.undo(line.id, actor: .user)
            refusal = nil
            model.settingsAnnounce(L10n.format("Undid: %@", line.sentence))
        } catch {
            let names = model.taxonomy.map { CatalogChangeLines.Names($0.current).all } ?? [:]
            let sentence = ProjectsCopy.sentence(for: error, names: names)
            refusal = (line.id, sentence)
            shakes[line.id, default: 0] += 1
            // VoiceOver hears the refusal too, not only the shake and the panel below the row.
            model.settingsAnnounce(sentence)
        }
        // The tree reads again too; this list reloads on the same bump.
        revision += 1
    }

    private func reload() {
        guard let editor = model.catalogEditor, let taxonomy = model.taxonomy else {
            lines = []
            hasMore = false
            return
        }
        do {
            let changes = try editor.changes(limit: shown + 1)
            hasMore = changes.count > shown
            lines = CatalogChangeLines.lines(Array(changes.prefix(shown)), names: CatalogChangeLines.Names(taxonomy.current))
            loadFailed = false
        } catch {
            Log.ui.warn("could not read the project change log (\(type(of: error)))")
            lines = []
            hasMore = false
            loadFailed = true
        }
        if let refusal, !lines.contains(where: { $0.id == refusal.id }) { self.refusal = nil }
    }
}
