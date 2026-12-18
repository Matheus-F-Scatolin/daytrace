import SwiftUI
import WorklensCore

/// Settings → Projects: the projects your time is grouped under, and "Learn from recent days".
///
/// It was Settings → Reports (#286) until the reports were cut (2026-10-05), then Settings → Log.
/// The Language picker moved to Capture, because it sets the language each summary is written in.
struct ProjectsSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            ProjectsList(model: model)
                .settingsAnchor(.projects, model: model, cornerRadius: ReaderTheme.Radius.field)
        }
    }
}

// MARK: - Projects

/// The names your time is grouped under, and the other names each goes by (#286). One row
/// per project with a ••• menu: Rename…, Add an alias…, Merge into, Delete. Renaming and adding
/// an alias edit in place — Return saves, Esc leaves it as it was.
///
/// F3: an edit the catalog refuses is answered on the row it was made on — the row shakes and
/// says, in a sentence with names (`ProjectsCopy`), what is in the way, with the fix right under
/// it: Merge into… for a project with stretches filed under it by hand, Show it for a name
/// another project already has. Aliases are chips; a project with none shows nothing.
///
/// D7: Delete and Remove an alias take effect at once and the toast offers Undo for five
/// seconds. Merge, which cannot be undone cleanly, asks first under the row, with what moves.
struct ProjectsList: View {
    @ObservedObject var model: AppModel
    @State private var projects: [ProjectEntry] = []
    @State private var editing: (key: String, isRename: Bool)?
    @State private var draft = ""
    /// The refused edit, on the row it was made on.
    @State private var refusal: Refusal?
    /// The learner's own failure, which belongs to no row.
    @State private var problem: String?
    @State private var learning = false
    @State private var learned: String?
    @State private var shakes: [String: Int] = [:]
    @State private var flashes: [String: Int] = [:]
    /// The merge waiting on its inline confirm.
    @State private var merging: PendingMerge?
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsScrollTo) private var scrollTo

    private struct PendingMerge: Equatable {
        let source: ProjectEntry
        let target: ProjectEntry
        let question: String
    }

    private struct Refusal: Equatable {
        let key: String
        let sentence: String
        let fix: ProjectsCopy.Fix?
    }

    /// The scroll id of a project's row, distinct from every section anchor.
    private static func rowID(_ key: String) -> String { "project-row:\(key)" }

    var body: some View {
        SettingsGroup(
            String(localized: "Projects", comment: "Settings group"),
            note: String(localized: "Your timeline and stats group your time under these names. The aliases are the other names they go by.", comment: "Settings note")
        ) {
            if model.projectCatalog == nil {
                emptyLine(String(localized: "Daytrace has not finished starting up.", comment: "Label"))
            } else if projects.isEmpty {
                emptyLine(String(localized: "No projects yet. A name seen on two separate days becomes one.", comment: "Label"))
            }
            ForEach(projects, id: \.key) { project in
                row(project)
                    .id(Self.rowID(project.key))
                    .transition(Theme.Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
            }
            HStack(spacing: 10) {
                Button(learning
                    ? L10n.format("Reading the last %@ days…", String(ProjectCatalog.learningWindow))
                    : String(localized: "Learn from recent days", comment: "Button")
                ) { learn() }
                    .buttonStyle(.settings)
                    .disabled(learning || model.projectCatalog == nil)
                Spacer(minLength: 0)
                if let learned { SettingsValueText(learned) }
            }
            .padding(.top, 12)
            if let problem {
                Text(problem)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: projects.map(\.key))
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: refusal)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: merging)
        .onAppear(perform: reload)
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.muted)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private func row(_ project: ProjectEntry) -> some View {
        let aliases = project.aliases ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let editing, editing.key == project.key, editing.isRename {
                        field(String(localized: "New name", comment: "Placeholder"), project)
                    } else {
                        Text(project.name).font(ReaderTheme.Size.rowTitle)
                    }
                    if let editing, editing.key == project.key, !editing.isRename {
                        field(L10n.format("Another name for %@", project.name), project)
                    } else if !aliases.isEmpty {
                        AliasChips(aliases: aliases)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(L10n.format("also %@", aliases.joined(separator: ", ")))
                    }
                }
                .settingsShake(shakes[project.key] ?? 0, reduceMotion: reduceMotion)
                Spacer(minLength: 0)
                menu(project, aliases: aliases)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            if let refusal, refusal.key == project.key {
                fixNote(refusal, project: project)
                    .padding(.bottom, 10)
                    .transition(Theme.Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
            }
            if let merging, merging.source.key == project.key {
                SettingsConfirm(
                    question: merging.question,
                    verb: String(localized: "Merge", comment: "Button"),
                    cancel: { self.merging = nil }
                ) {
                    confirmMerge(merging)
                }
                .padding(.bottom, 10)
            }
        }
        .settingsFlash(flashes[project.key] ?? 0)
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private func menu(_ project: ProjectEntry, aliases: [String]) -> some View {
        Menu {
            Button(String(localized: "Rename…", comment: "Menu")) { begin(project, rename: true) }
            Button(String(localized: "Add an alias…", comment: "Menu")) { begin(project, rename: false) }
            if !aliases.isEmpty {
                Menu(String(localized: "Remove an alias", comment: "Menu")) {
                    ForEach(aliases, id: \.self) { alias in
                        Button(alias) { removeAlias(alias, from: project) }
                    }
                }
            }
            if projects.count > 1 {
                Menu(String(localized: "Merge into", comment: "Menu")) {
                    ForEach(projects.filter { $0.key != project.key }, id: \.key) { other in
                        Button(other.name) { merge(project, into: other) }
                    }
                }
            }
            Divider()
            Button(String(localized: "Delete", comment: "Menu"), role: .destructive) { delete(project) }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(ReaderTheme.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.format("More for %@", project.name))
    }

    /// The sentence under a refused row, and the fix it offers.
    private func fixNote(_ refusal: Refusal, project: ProjectEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(ReaderTheme.warn)
                    .font(ReaderTheme.Size.small)
                    .accessibilityHidden(true)
                Text(refusal.sentence)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                switch refusal.fix {
                case .mergeInto:
                    let others = projects.filter { $0.key != project.key }
                    if !others.isEmpty {
                        SettingsValueText(String(localized: "Merge into", comment: "Menu"))
                        ForEach(others.prefix(4), id: \.key) { other in
                            Button(other.name) { merge(project, into: other) }
                                .buttonStyle(.settings)
                        }
                        if others.count > 4 {
                            Menu(String(localized: "Another…", comment: "Menu")) {
                                ForEach(others.dropFirst(4), id: \.key) { other in
                                    Button(other.name) { merge(project, into: other) }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                case let .show(owner):
                    if projects.contains(where: { $0.key == owner }) {
                        Button(String(localized: "Show it", comment: "Button")) { show(owner) }
                            .buttonStyle(.settings)
                    }
                case nil:
                    EmptyView()
                }
                Button(String(localized: "Dismiss", comment: "Button")) { self.refusal = nil }
                    .buttonStyle(.settingsMutedLink)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.accentSoft))
        .accessibilityElement(children: .contain)
    }

    private func field(_ prompt: String, _ project: ProjectEntry) -> some View {
        TextField(prompt, text: $draft)
            .textFieldStyle(SettingsFieldStyle(width: 240))
            .focused($fieldFocused)
            .onSubmit { commit(project) }
            .onExitCommand { editing = nil }
            .onAppear { fieldFocused = true }
    }

    private func begin(_ project: ProjectEntry, rename: Bool) {
        draft = rename ? project.name : ""
        editing = (project.key, rename)
    }

    private func commit(_ project: ProjectEntry) {
        guard let editing else { return }
        let value = draft.trimmingCharacters(in: .whitespaces)
        self.editing = nil
        guard !value.isEmpty else { return }
        if editing.isRename {
            guard value != project.name else { return }
            edit(project.key, toast: String(localized: "Project renamed", comment: "Toast")) { try $0.rename(key: project.key, to: value) }
        } else {
            edit(project.key, toast: String(localized: "Alias added", comment: "Toast")) { try $0.addAlias(value, to: project.key) }
        }
    }

    /// D7: Merge into asks first, under the row, with what moves.
    private func merge(_ project: ProjectEntry, into other: ProjectEntry) {
        let stretches = (try? model.projectCatalog?.stretchesFiled(under: project.key)) ?? 0
        refusal = nil
        merging = PendingMerge(
            source: project, target: other,
            question: ProjectsCopy.mergeQuestion(
                source: project.name, target: other.name, stretches: stretches, aliases: project.aliases?.count ?? 0)
        )
    }

    private func confirmMerge(_ pending: PendingMerge) {
        merging = nil
        let done = edit(pending.source.key, toast: nil) { try $0.merge(key: pending.source.key, into: pending.target.key) }
        if done {
            flashes[pending.target.key, default: 0] += 1
            model.settingsAnnounce(L10n.format("Merged %@ into %@", pending.source.name, pending.target.name))
        }
    }

    /// D7: the row folds away; Undo puts the project back where it stood.
    private func delete(_ project: ProjectEntry) {
        var forgotten: ProjectCatalog.Forgotten?
        guard edit(project.key, toast: nil, { forgotten = try $0.forget(key: project.key) }), let forgotten else { return }
        // A merge waiting on either end of it has nothing left to ask about.
        if let merging, merging.source.key == project.key || merging.target.key == project.key { self.merging = nil }
        model.settingsToast(L10n.format("Deleted %@", project.name)) {
            undo(project.key) { try $0.restore(forgotten) }
        }
    }

    /// D7: Undo adds the alias back.
    private func removeAlias(_ alias: String, from project: ProjectEntry) {
        guard edit(project.key, toast: nil, { try $0.removeAlias(alias, from: project.key) }) else { return }
        model.settingsToast(L10n.format("Removed alias %@", alias)) {
            undo(project.key) { try $0.addAlias(alias, to: project.key) }
        }
    }

    /// Runs an Undo, then lights the row it brought back. A refusal (a name taken meanwhile)
    /// lands on the row like any other, when the row is there to land on, or under the list.
    private func undo(_ key: String, _ change: (ProjectCatalog) throws -> Void) {
        guard let catalog = model.projectCatalog else { return }
        do {
            try change(catalog)
            reload()
            // A row that comes back is drawn first, then lit, or its flash would have nothing to
            // change from.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                flashes[key, default: 0] += 1
            }
        } catch {
            reload()
            let names = Dictionary(projects.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
            let sentence = ProjectsCopy.sentence(for: error, names: names)
            if projects.contains(where: { $0.key == key }) {
                refusal = Refusal(key: key, sentence: sentence, fix: ProjectsCopy.fix(for: error))
                shakes[key, default: 0] += 1
            } else {
                problem = sentence
            }
        }
    }

    /// "Show it": the row that already has the name, scrolled to and lit for a moment.
    private func show(_ key: String) {
        refusal = nil
        scrollTo(Self.rowID(key))
        flashes[key, default: 0] += 1
    }

    private func reload() {
        projects = model.projectCatalog?.projects ?? []
    }

    /// Runs one edit; a refusal lands on `key`'s row, shaking it, in the sentence Settings uses.
    /// Returns whether it went through.
    @discardableResult
    private func edit(_ key: String, toast: String?, _ change: (ProjectCatalog) throws -> Void) -> Bool {
        guard let catalog = model.projectCatalog else { return false }
        problem = nil
        defer { reload() }
        do {
            try change(catalog)
            refusal = nil
            if let toast { model.settingsToast(toast) }
            return true
        } catch {
            let names = Dictionary(projects.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
            refusal = Refusal(key: key, sentence: ProjectsCopy.sentence(for: error, names: names), fix: ProjectsCopy.fix(for: error))
            shakes[key, default: 0] += 1
            return false
        }
    }

    private func learn() {
        guard let catalog = model.projectCatalog else { return }
        learning = true
        problem = nil
        Task {
            do {
                // #51: learning by hand adds spellings and creates nothing new. With a plan the
                // curator creates projects, behind its bar and its change log; without one, nothing does.
                let change = try catalog.learn(upTo: DayBoundaries.dayString(Date()), mode: .aliasesOnly)
                let names = change.addedProjects.map(\.name)
                let spellings = change.addedAliases.values.reduce(0) { $0 + $1.count }
                if change.isEmpty {
                    learned = String(localized: "Nothing new since the last look.", comment: "Label")
                } else if names.isEmpty {
                    learned = L10n.plural(count: spellings, one: "Found %lld new alias", other: "Found %lld new aliases")
                } else {
                    learned = L10n.format("Found %@", ListFormatter.localizedString(byJoining: names))
                }
            } catch {
                problem = ProjectsCopy.sentence(for: error, names: [:])
            }
            learning = false
            reload()
        }
    }
}

/// A project's other names as small chips, wrapping onto a second line when there are many.
private struct AliasChips: View {
    let aliases: [String]

    var body: some View {
        WrappingStack(spacing: 4, lineSpacing: 4) {
            ForEach(aliases, id: \.self) { alias in
                Text(alias)
                    .font(ReaderTheme.Size.chip)
                    .foregroundStyle(ReaderTheme.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).fill(ReaderTheme.rail))
                    .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.line))
            }
        }
    }
}

/// Left-to-right, wrapping to a new line when the next view would not fit.
struct WrappingStack: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
