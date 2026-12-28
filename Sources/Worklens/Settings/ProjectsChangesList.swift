import SwiftUI
import WorklensCore

/// Settings → Projects → What changed (#52): every change to the project list, newest first, in
/// plain words (`CatalogChangeLines`), who made it (you, Daytrace, the curator, an agent by its
/// name, the move to groups) and when, each with Undo while it can be undone.
///
/// UX 38: folded, it is one row with the newest line; "See all" unfolds the rest by day.
///
/// Nothing here badges or nags: the list is there for whoever scrolls to it. A refused Undo says
/// why under its line, in the editor's reason put in plain words (`ProjectsCopy`).
struct ProjectsChangesList: View {
    @ObservedObject var model: AppModel
    @Binding var revision: Int
    /// The project an Undo here brought back or changed, for the list above to show.
    @Binding var restored: String?
    @State private var lines: [CatalogChangeLine] = []
    /// More lines than `shown` exist in the log.
    @State private var hasMore = false
    @State private var shown = Self.page
    /// The line whose Undo was refused, and why.
    @State private var refusal: (id: Int64, sentence: String)?
    @State private var shakes: [Int64: Int] = [:]
    @State private var loadFailed = false
    @State private var isOpen = false
    /// Every change in the log, not only the lines shown.
    @State private var total = 0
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
            if let newest = lines.first {
                head(newest)
                if isOpen {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(CatalogChangeLines.days(lines, now: Date())) { day in
                            Text(day.title)
                                .font(ReaderTheme.Size.small.weight(.medium))
                                .foregroundStyle(ReaderTheme.muted)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 15)
                                .padding(.bottom, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .bottom) { SettingsHairline() }
                            ForEach(day.lines) { line in
                                ChangeRow(
                                    line: line, refusal: refusal?.id == line.id ? refusal?.sentence : nil,
                                    shakes: shakes[line.id] ?? 0, undo: { undo(line) }, dismiss: { refusal = nil }
                                )
                                .transition(Theme.Motion.transition(.opacity, reduceMotion: reduceMotion))
                            }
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
                    .settingsReveal()
                }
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

    /// The one row that always shows: the newest line, or how many there are once it is open.
    private func head(_ newest: CatalogChangeLine) -> some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                if isOpen {
                    Text(CatalogChangeLines.total(max(total, lines.count)))
                        .foregroundStyle(ReaderTheme.text)
                        .transition(.opacity)
                } else {
                    (Text(newest.sentence).foregroundColor(ReaderTheme.text)
                        + Text(verbatim: " \u{00B7} " + CatalogChangeLines.detail(newest, now: Date()))
                        .font(ReaderTheme.Size.small)
                        .foregroundColor(ReaderTheme.muted))
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .font(ReaderTheme.Size.rowTitle)
            .animation(Theme.Motion.crossfade, value: isOpen)
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsDisclosureButton(
                title: isOpen ? String(localized: "Hide", comment: "Button") : String(localized: "See all", comment: "Button"),
                isOpen: $isOpen,
                accessibilityName: String(localized: "What changed", comment: "Settings group"))
        }
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private func undo(_ line: CatalogChangeLine) {
        guard let editor = model.catalogEditor else { return }
        let before = model.taxonomy?.current
        do {
            try editor.undo(line.id, actor: .user)
            refusal = nil
            if let before, let after = model.taxonomy?.current {
                restored = ProjectsTree.touched(from: before, to: after)
            }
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
            total = 0
            hasMore = false
            return
        }
        do {
            let changes = try editor.changes(limit: shown + 1)
            hasMore = changes.count > shown
            lines = CatalogChangeLines.lines(Array(changes.prefix(shown)), names: CatalogChangeLines.Names(taxonomy.current))
            total = try editor.changeCount()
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

/// One change under its day: what, who and when, and Undo as a quiet link that takes the full
/// text colour while the pointer is on the row.
private struct ChangeRow: View {
    let line: CatalogChangeLine
    let refusal: String?
    let shakes: Int
    let undo: () -> Void
    let dismiss: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ControlsRow(spacing: 14) {
                    Text(line.sentence)
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(line.undone ? ReaderTheme.muted : ReaderTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                } controls: {
                    // It names whichever client made the change, so it can be long.
                    Text(CatalogChangeLines.byline(line))
                        .font(ReaderTheme.Size.small)
                        .foregroundStyle(ReaderTheme.muted)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .settingsShake(shakes, reduceMotion: reduceMotion)
                Group {
                    if line.undone {
                        Text(String(localized: "Undone", comment: "Label"))
                            .font(ReaderTheme.Size.rowDetail)
                            .foregroundStyle(ReaderTheme.faint)
                    } else if line.canUndo {
                        Button(String(localized: "Undo", comment: "Button"), action: undo)
                            .buttonStyle(SettingsLinkStyle(muted: true, lifted: hovered))
                            .accessibilityLabel(L10n.format("Undo: %@", line.sentence))
                    }
                }
                .fixedSize()
                .frame(minWidth: 46, alignment: .trailing)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 40)
            if let refusal {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(ReaderTheme.warn)
                        .font(ReaderTheme.Size.small)
                        .accessibilityHidden(true)
                    Text(refusal)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(String(localized: "Dismiss", comment: "Button"), action: dismiss)
                        .buttonStyle(.settingsMutedLink)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.accentSoft))
                .padding(.bottom, 10)
                .settingsReveal()
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .overlay(alignment: .bottom) { SettingsHairline() }
    }
}
