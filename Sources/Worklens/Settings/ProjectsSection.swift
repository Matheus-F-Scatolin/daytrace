import SwiftUI
import WorklensCore

/// Settings → Projects: the projects your time is grouped under, by group, and what changed in
/// that list (#52).
///
/// It was Settings → Reports (#286) until the reports were cut (2026-10-05), then Settings → Log.
/// The Language picker moved to Capture, because it sets the language each summary is written in.
struct ProjectsSection: View {
    @ObservedObject var model: AppModel
    /// Bumped by every edit and every Undo, so the tree and the change log both read again.
    @State private var revision = 0
    /// The project an Undo in What changed touched, until the list has shown it.
    @State private var restored: String?

    var body: some View {
        ProjectsList(model: model, revision: $revision, restored: $restored)
            // UX 25: a stretch moved in the detail window is a line here too.
            .onChange(of: model.todayDetailFiling) { revision += 1 }
    }
}

extension AppModel {
    /// #52: the one writer of the catalog, for Settings' edits and Undo. Nil until the stack is up.
    var catalogEditor: CatalogEditor? {
        guard let db, let taxonomy else { return nil }
        return CatalogEditor(db: db, taxonomy: taxonomy)
    }
}

// MARK: - Projects

/// The catalog as a tree (#52, UX 36): one row per group, closed until you click it, one open at a
/// time. An open group shows its active and cooling projects; the dormant and archived ones wait
/// behind a link at its foot. A project says its status only when it is out of the ordinary, and
/// its aliases and ••• menu show under the pointer (`ProjectRow`): Rename…, Add an alias…, Move to,
/// Merge into, Remove a rule, Revive, Archive, Delete. "Find a project" in the heading opens every
/// group with a match, quiet projects included. What is counted, quiet or found is `ProjectsTree`'s.
///
/// Whatever a change touched is shown: its group opens, its quiet rows unfold when it is one of
/// them, and the page scrolls to the row and lights it (`reveal`).
///
/// UX 37: a project's or a group's name is edited where it stands (`InlineName`), an alias goes
/// by the x its chip shows under the pointer, and Move to ends with New group….
///
/// Every edit goes through `CatalogEditor` as you, so each one is a line in What changed below,
/// and its toast offers Undo for five seconds. Renaming and adding an alias edit in place: Return
/// saves, Esc leaves it as it was, and so does an empty name.
///
/// F3: an edit the catalog refuses is answered on the row it was made on: the row shakes and
/// says, in a sentence with names (`ProjectsCopy`), what is in the way, with the fix right under
/// it (Show it, for a name another project already has). Aliases are chips; a project with none
/// shows nothing.
///
/// D7: Merge into asks first, under the row, with what moves. Delete takes effect at once, with
/// Undo in its toast; it is refused while stretches are filed under the project by hand, and the
/// refusal offers Merge into, which keeps them.
struct ProjectsList: View {
    @ObservedObject var model: AppModel
    @Binding var revision: Int
    @Binding var restored: String?
    @State private var taxonomy: Taxonomy?
    @State private var tree = ProjectsTree(sections: [])
    /// The group that is open, by its section id.
    @State private var openGroup: String?
    /// The groups whose dormant and archived projects are unfolded.
    @State private var unfolded: Set<String> = []
    /// What is typed in "Find a project".
    @State private var query = ""
    /// The open group whose name is under the pointer.
    @State private var nameHovered: String?
    /// The name being typed over: a project's key, or `groupKey(_:)` for a group's heading.
    @State private var renaming: String?
    /// The extra name or the new group being typed on a project's row.
    @State private var editing: Editing?
    @State private var draft = ""
    /// The refused edit, on the row it was made on.
    @State private var refusal: Refusal?
    /// A failure that belongs to no row: the learner's, or an Undo whose row is gone.
    @State private var problem: String?
    @State private var learning = false
    @State private var learned: String?
    @State private var shakes: [String: Int] = [:]
    @State private var flashes: [String: Int] = [:]
    /// The merge waiting on its inline confirm.
    @State private var merging: PendingMerge?
    /// The new project being typed, with the group it goes in; nil when the row is closed.
    @State private var adding: NewProject?
    /// How much of the page shows at once.
    @State private var pageHeight: CGFloat = 0
    /// The row whose field has the caret: one value each, so it moves from one open field to another.
    @FocusState private var fieldFocused: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsScrollTo) private var scrollTo

    private struct Editing: Hashable {
        enum Field { case alias, newGroup }
        let key: String
        let field: Field
    }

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

    private struct NewProject: Equatable {
        var name = ""
        var group: String?
    }

    /// The refusal key of the new-project row.
    private static let newRowKey = "\u{1}new"

    /// The key a group's heading is edited, shaken and refused under, apart from every project's.
    private static func groupKey(_ key: String) -> String { "\u{1}group:\(key)" }

    /// What shakes when the field under a project's row is sent empty.
    private static func fieldKey(_ key: String) -> String { "\u{1}field:\(key)" }

    /// The scroll id of a project's row, distinct from every section anchor.
    private static func rowID(_ key: String) -> String { "project-row:\(key)" }

    /// The scroll id of a group's top, and of all of it with some room around.
    private static func sectionID(_ id: String) -> String { "project-group:\(id)" }
    private static func wholeID(_ id: String) -> String { "project-group-whole:\(id)" }

    private var isFinding: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var allProjects: [ProjectEntry] {
        (taxonomy?.projectList ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        // What changed is in here so that it glides with the rows folding above, not through them.
        VStack(alignment: .leading, spacing: 30) {
            catalog
                .settingsAnchor(.projects, model: model, cornerRadius: ReaderTheme.Radius.field)
            ProjectsChangesList(model: model, revision: $revision, restored: $restored)
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: tree)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: refusal)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: merging)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: adding)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: editing)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: openGroup)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: unfolded)
        // UX 6: with the caret elsewhere, Esc closes what is being typed before it leaves the page.
        .settingsEscapeLayer(isOpen: editing != nil) { cancelEditing() }
        .settingsEscapeLayer(isOpen: adding != nil) { cancelNew() }
        .settingsEscapeLayer(isOpen: refusal != nil) { refusal = nil }
        .onGeometryChange(for: CGFloat.self) { $0.bounds(of: .scrollView(axis: .vertical))?.height ?? 0 } action: { pageHeight = $0 }
        .onAppear { reload() }
        // Another process, the MCP server say, may have changed the list while you were away.
        .onReceive(Self.cameBack, perform: refreshed)
        .onChange(of: openGroup) { _, _ in dropHidden() }
        .onChange(of: unfolded) { _, _ in dropHidden() }
        .onChange(of: revision) { _, _ in reload() }
        .onChange(of: restored) { _, key in
            guard let key else { return }
            restored = nil
            reload()
            reveal(key)
        }
        .onChange(of: query) { _, _ in
            // The list is drawn anew as you type, and a field in it would take the caret back.
            renaming = nil
            editing = nil
            merging = nil
            dropHidden()
            if isFinding, tree.finding(query).isEmpty { model.settingsAnnounce(nothingFound) }
        }
    }

    private var catalog: some View {
        SettingsGroup(
            String(localized: "Projects", comment: "Settings group"),
            note: String(localized: "Your timeline groups your time under these. Time that fits no project shows as Group · general.", comment: "Settings note"),
            trailing: { if !allProjects.isEmpty { ProjectFindField(query: $query) } }
        ) {
            let matches = tree.finding(query)
            if taxonomy == nil {
                emptyLine(String(localized: "Daytrace has not finished starting up.", comment: "Label"))
            } else if allProjects.isEmpty {
                emptyLine(String(localized: "No projects yet. A name seen on two separate days becomes one.", comment: "Label"))
            } else if isFinding, matches.isEmpty {
                emptyLine(nothingFound, font: ReaderTheme.Size.control, room: 16)
            }
            if isFinding {
                ForEach(matches) { sectionView($0.section, match: $0) }
            } else {
                ForEach(tree.sections) { section in
                    sectionView(section)
                        // A new group unfolds with the project that made it.
                        .transition(Theme.Motion.transition(.opacity.combined(with: .offset(y: -6)), reduceMotion: reduceMotion))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Button(String(localized: "Add a project", comment: "Button")) { adding == nil ? beginAdding() : cancelNew() }
                        .buttonStyle(.settings)
                        .disabled(taxonomy == nil)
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
                if adding != nil {
                    newProjectRow
                        .scrollTarget(Self.newRowKey, above: 40, below: 40)
                        .settingsReveal()
                }
            }
            // The form leaves with its button, folding up under it, instead of fading over the rows that
            // open above. The room around is for the focus rings.
            .padding([.horizontal, .bottom], 12)
            .clipped()
            .padding([.horizontal, .bottom], -12)
            .geometryGroup()
            if let problem {
                Text(problem)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
    }

    // MARK: Pieces

    private var nothingFound: String {
        L10n.format("Nothing is called “%@”.", query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func emptyLine(_ text: String, font: Font = ReaderTheme.Size.rowDetail, room: CGFloat = 12) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(ReaderTheme.muted)
            .padding(.vertical, room)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { SettingsHairline() }
    }

    /// A group and, while it is open, its projects. With a `match` it is open and shows what was found.
    private func sectionView(_ section: ProjectsTree.Section, match: ProjectsTree.Match? = nil) -> some View {
        let isOpen = match != nil || openGroup == section.id
        let title = section.group?.name ?? String(localized: "Not in a group", comment: "Label")
        let nameKey = section.group.map { Self.groupKey($0.key) }
        return VStack(alignment: .leading, spacing: 0) {
            ProjectGroupRow(
                title: title, count: section.rows.count, isOpen: isOpen, isFixed: match != nil,
                isOnName: isOpen && nameHovered == section.id, isRenaming: nameKey != nil && renaming == nameKey,
                rename: nameKey.map { key in { rename(group: section, key) } },
                toggle: { toggle(section) }
            ) {
                // One view, open or closed, so the name travels with its row instead of fading into another.
                if let group = section.group, let nameKey {
                    InlineName(
                        name: group.name, prompt: String(localized: "New name", comment: "Placeholder"),
                        label: match.flatMap { $0.name.contains(where: \.matches) ? $0.name.marked : nil },
                        isEditing: isRenaming(nameKey), shakes: shakes[nameKey] ?? 0,
                        verdict: { typed in taxonomy.map { ProjectNaming.group(group.key, typed: typed, in: $0) } ?? .same },
                        save: { rename(group, to: $0) }, refused: { refuseName(nameKey, $0, $1) },
                        hovering: { on in
                            if on { nameHovered = section.id } else if nameHovered == section.id { nameHovered = nil }
                        }
                    )
                    .foregroundStyle(match?.name.contains(where: \.matches) == true ? ReaderTheme.muted : ReaderTheme.text)
                } else {
                    Text(title)
                        .foregroundStyle(ReaderTheme.text)
                        .allowsHitTesting(false)
                }
            }
            if let refusal, refusal.key == nameKey {
                fixNote(refusal, key: refusal.key)
                    .padding(.bottom, 10)
                    .settingsReveal()
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    if let match {
                        ForEach(match.rows) { rowView($0.row, match: $0) }
                    } else {
                        ForEach(section.rows + (unfolded.contains(section.id) ? section.quiet : [])) { row in
                            rowView(row).settingsReveal()
                        }
                        quietLink(section)
                    }
                }
                .padding(.bottom, 10)
                .settingsReveal()
            }
        }
        // Folding rows never draw over the next group; the hover wash and the light still reach past the edge.
        .padding(.horizontal, 12)
        .clipped()
        .padding(.horizontal, -12)
        .overlay(alignment: .bottom) { SettingsHairline() }
        // It moves as one piece. The row's own animations would otherwise carry its name, its count
        // and its chevron to the new place each at its own pace.
        .geometryGroup()
        .scrollTarget(Self.sectionID(section.id), above: 60)
        .scrollTarget(Self.wholeID(section.id), above: 20, below: 20)
    }

    /// "Show 3 dormant" at an open group's foot, then "Hide dormant".
    @ViewBuilder
    private func quietLink(_ section: ProjectsTree.Section) -> some View {
        let isUnfolded = unfolded.contains(section.id)
        if let title = section.quietTitle(unfolded: isUnfolded) {
            Button {
                if isUnfolded { unfolded.remove(section.id) } else { unfolded.insert(section.id) }
            } label: {
                Text(title).contentTransition(.opacity)
            }
            .buttonStyle(.settingsMutedLink)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .padding(.leading, 18)
        }
    }

    private func rowView(_ row: ProjectsTree.Row, match: ProjectsTree.Match.Row? = nil) -> some View {
        let project = row.project
        // A row that is only here because its group's name matched reads as it always does.
        let label = match.flatMap { $0.name.contains(where: \.matches) ? $0.name.marked : nil }
        let isMarked = label != nil || match?.aliases.isEmpty == false
        return VStack(alignment: .leading, spacing: 0) {
            ProjectRow(
                row: row, found: match?.aliases ?? [], query: match == nil ? "" : query, isRenaming: renaming == project.key,
                removeAlias: { removeAlias($0, from: project) }
            ) {
                InlineName(
                    name: project.name, prompt: String(localized: "New name", comment: "Placeholder"), label: label,
                    isEditing: isRenaming(project.key), shakes: 0,
                    verdict: { typed in taxonomy.map { ProjectNaming.project(project.key, typed: typed, in: $0) } ?? .same },
                    save: { rename(project, to: $0) }, refused: { refuseName(project.key, $0, $1) }
                )
                .foregroundStyle(isMarked || row.isOff ? ReaderTheme.muted : ReaderTheme.text)
            } actions: {
                menuItems(row)
            }
            .settingsShake(shakes[project.key] ?? 0, reduceMotion: reduceMotion)
            Group {
                if let editing, editing.key == project.key { tail(editing, project) }
                if let refusal, refusal.key == project.key {
                    fixNote(refusal, key: project.key)
                        .padding(.bottom, 10)
                        .settingsReveal()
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
            .padding(.leading, 18)
        }
        .settingsFlash(flashes[project.key] ?? 0)
        // Below, enough to clear the toast its own edit raises.
        .scrollTarget(Self.rowID(project.key), above: 40, below: 80)
    }

    /// The field under a project's row: another name for it, or the new group it moves to.
    private func tail(_ editing: Editing, _ project: ProjectEntry) -> some View {
        let isAlias = editing.field == .alias
        let commit = { isAlias ? commitAlias(project) : commitGroup(project) }
        return HStack(spacing: 10) {
            field(
                isAlias ? L10n.format("Another name for %@", project.name)
                    : String(localized: "Name of the new group", comment: "Placeholder"),
                commit: commit)
                .id(editing)
            Button(String(localized: "Cancel", comment: "Button")) { cancelEditing() }
                .buttonStyle(.settings)
            Button(String(localized: "Save", comment: "Button"), action: commit)
                .buttonStyle(.settingsPrimary)
        }
        .settingsShake(shakes[Self.fieldKey(project.key)] ?? 0, reduceMotion: reduceMotion)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .settingsReveal()
    }

    @ViewBuilder
    private func menuItems(_ row: ProjectsTree.Row) -> some View {
        let project = row.project
        let others = allProjects.filter { $0.key != project.key }
        let destinations = taxonomy.map { ProjectsTree.destinations(for: project, in: $0) } ?? []
        let rules = taxonomy.map { ProjectsTree.rules(for: project.key, in: $0) } ?? []
        Button(String(localized: "Rename…", comment: "Menu")) { isRenaming(project.key).wrappedValue = true }
        Button(String(localized: "Add an alias…", comment: "Menu")) { begin(project, .alias) }
        Menu(String(localized: "Move to", comment: "Menu")) {
            ForEach(destinations, id: \.key) { group in
                Button(group.name) { move(project, to: group) }
            }
            if project.group != nil {
                Divider()
                Button(String(localized: "No group", comment: "Menu")) { move(project, to: nil) }
            }
            Divider()
            Button(String(localized: "New group…", comment: "Menu")) { begin(project, .newGroup) }
        }
        if !others.isEmpty {
            Menu(String(localized: "Merge into", comment: "Menu")) {
                ForEach(others, id: \.key) { other in
                    Button(other.name) { merge(project, into: other) }
                }
            }
        }
        if !rules.isEmpty {
            Menu(String(localized: "Remove a rule", comment: "Menu")) {
                ForEach(rules, id: \.id) { rule in
                    Button(CatalogChangeLines.ruleLabel(rule)) { removeRule(rule, from: project) }
                }
            }
        }
        Divider()
        if row.status == .dormant || row.status == .archived {
            Button(String(localized: "Revive", comment: "Menu")) { revive(project) }
        }
        if row.status != .archived {
            Button(String(localized: "Archive", comment: "Menu")) { archive(project) }
        }
        Button(String(localized: "Delete", comment: "Menu"), role: .destructive) { delete(project) }
    }

    /// The row a new project is typed into: its name, the group it goes in, Add and Cancel.
    private var newProjectRow: some View {
        let groups = taxonomy?.groupList ?? []
        return VStack(alignment: .leading, spacing: 0) {
            NewProjectLine {
                TextField(
                    String(localized: "Project name", comment: "Placeholder"),
                    text: Binding(get: { adding?.name ?? "" }, set: { adding?.name = $0 })
                )
                .textFieldStyle(SettingsFieldStyle())
                .focused($fieldFocused, equals: Self.newRowKey)
                .onSubmit(commitNew)
                .onExitCommand { cancelNew() }
                // Next turn, once the field is in the window.
                .onAppear { DispatchQueue.main.async { fieldFocused = Self.newRowKey } }
                .pointerBackAfterTyping()
                SettingsMenu(
                    label: String(localized: "Group", comment: "VoiceOver label"),
                    options: groups.map { ($0.key, $0.name) } + [(nil, String(localized: "No group", comment: "Menu"))],
                    selection: adding?.group
                ) { adding?.group = $0 }
                HStack(spacing: 10) {
                    Button(String(localized: "Cancel", comment: "Button")) { cancelNew() }
                        .buttonStyle(.settings)
                    Button(String(localized: "Add", comment: "Button"), action: commitNew)
                        .buttonStyle(.settingsPrimary)
                        .disabled((adding?.name ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .settingsShake(shakes[Self.newRowKey] ?? 0, reduceMotion: reduceMotion)
            .padding(.vertical, 10)
            if let refusal, refusal.key == Self.newRowKey {
                fixNote(refusal, key: Self.newRowKey)
                    .padding(.bottom, 10)
            }
        }
    }

    /// The sentence under a refused row, and the fix it offers.
    private func fixNote(_ refusal: Refusal, key: String) -> some View {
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
                if case let .show(owner) = refusal.fix, owner != key, tree.section(holding: owner) != nil {
                    Button(String(localized: "Show it", comment: "Button")) { show(owner) }
                        .buttonStyle(.settings)
                }
                if refusal.fix == .mergeInto, let project = allProjects.first(where: { $0.key == key }) {
                    let others = allProjects.filter { $0.key != key }
                    if !others.isEmpty {
                        Menu(String(localized: "Merge into", comment: "Menu")) {
                            ForEach(others, id: \.key) { other in
                                Button(other.name) { merge(project, into: other) }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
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

    private func field(_ prompt: String, commit: @escaping () -> Void) -> some View {
        TextField(prompt, text: $draft)
            .textFieldStyle(SettingsFieldStyle(width: 240))
            .focused($fieldFocused, equals: editing?.key)
            .onSubmit(commit)
            .onExitCommand { cancelEditing() }
            // Next turn, once the field is in the window.
            .onAppear {
                DispatchQueue.main.async {
                    fieldFocused = editing?.key
                    // It followed its project to another group with text in it: go on after the text,
                    // which taking the caret selects.
                    guard !draft.isEmpty else { return }
                    DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
                }
            }
            .pointerBackAfterTyping()
    }

    // MARK: Opening

    /// One group is open at a time.
    private func toggle(_ section: ProjectsTree.Section) {
        openGroup = openGroup == section.id ? nil : section.id
        if openGroup != nil { see(group: section) }
    }

    /// The rest of a group opened near the bottom comes into view; one taller than the page starts
    /// at its top.
    private func see(group section: ProjectsTree.Section) {
        let rows = section.rows.count + (unfolded.contains(section.id) ? section.quiet.count : 0)
        // Its own row, its projects, the link at its foot and the room around it.
        let height = 44 + CGFloat(rows) * 36 + (section.quiet.isEmpty ? 0 : 28) + 10 + 40
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard openGroup == section.id else { return }
            if height > pageHeight {
                scrollTo(Self.sectionID(section.id), anchor: .top)
            } else {
                scrollTo(Self.wholeID(section.id), anchor: nil)
            }
        }
    }

    /// Brings a field or a question that just opened into view, once it has unfolded.
    private func see(_ id: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            scrollTo(id, anchor: nil)
        }
    }

    /// Whether the row an edit was made on is drawn: a project's, a group's name or the new-project row.
    private func isShown(_ key: String) -> Bool {
        if key == Self.newRowKey { return adding != nil }
        if let group = tree.sections.first(where: { Self.groupKey($0.id) == key }) {
            return isFinding ? tree.finding(query).contains { $0.id == group.id } : openGroup == group.id
        }
        return tree.shows(key, open: openGroup, unfolded: unfolded, finding: query)
    }

    /// Drops what was half done on a row that is no longer drawn, so it neither comes back with
    /// the row nor holds on to Esc.
    private func dropHidden() {
        if let renaming, !isShown(renaming) { self.renaming = nil }
        if let editing, !isShown(editing.key) { self.editing = nil }
        if let merging, !isShown(merging.source.key) { self.merging = nil }
        if let refusal, !isShown(refusal.key) { self.refusal = nil }
    }

    /// VoiceOver's Rename on a group's row, which may still be closed.
    private func rename(group section: ProjectsTree.Section, _ key: String) {
        openGroup = section.id
        isRenaming(key).wrappedValue = true
    }

    // MARK: Edits

    private func isRenaming(_ key: String) -> Binding<Bool> {
        Binding(get: { renaming == key }, set: { open in
            if open {
                renaming = key
                refusal = nil
            } else if renaming == key {
                renaming = nil
                if refusal?.key == key { refusal = nil }
            }
        })
    }

    private func begin(_ project: ProjectEntry, _ field: Editing.Field) {
        cancelNew()
        draft = ""
        editing = Editing(key: project.key, field: field)
        see(Self.rowID(project.key))
    }

    /// Closes the field under a row, with the refusal it was given.
    private func cancelEditing() {
        if let editing, refusal?.key == editing.key { refusal = nil }
        editing = nil
    }

    private func rename(_ project: ProjectEntry, to name: String) {
        if edit(project.key, .rename(.project(project.key), to: name), toast: L10n.format("Renamed “%@” to %@", project.name, name)) != nil {
            settle(project.key)
        }
    }

    private func rename(_ group: ProjectGroup, to name: String) {
        let change = edit(
            Self.groupKey(group.key), .rename(.group(group.key), to: name),
            toast: L10n.format("Renamed the group “%@” to %@", group.name, name))
        // Renamed out of what was typed in Find: show where it went.
        if change != nil, isFinding { reveal(group: group.key) }
    }

    /// A name that cannot be saved: the field shakes and stays, and one that something else has
    /// says whose it is.
    private func refuseName(_ key: String, _ verdict: ProjectNaming.Verdict, _ typed: String) {
        guard case let .taken(owner) = verdict else {
            shakes[key, default: 0] += 1
            return
        }
        let error = CatalogEditorError.spellingTaken(typed.trimmingCharacters(in: .whitespacesAndNewlines), owner: owner)
        let isGroup = taxonomy?.groupList.contains { Self.groupKey($0.key) == key } ?? false
        refuse(key, ProjectsCopy.sentence(for: error, names: isGroup ? groupNames : names), fix: isGroup ? nil : .show(projectKey: owner))
        if let refusal { model.settingsAnnounce(refusal.sentence) }
    }

    private var groupNames: [String: String] {
        taxonomy.map { CatalogChangeLines.Names($0).groups } ?? [:]
    }

    private func commitAlias(_ project: ProjectEntry) {
        let value = draft.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else {
            shakes[Self.fieldKey(project.key), default: 0] += 1
            return
        }
        // Refused, the field stays with what was typed, as a refused name does.
        if project.matches(value) {
            // Its own name or an alias it has: the editor would change nothing, so say so here.
            refuse(project.key, ProjectsCopy.alreadyGoesBy(project: project.name, alias: value))
        } else {
            // Only the change goes to the editor, so an alias another writer added since this list
            // was read is kept.
            let change = edit(
                project.key, .updateProject(key: project.key, ProjectPatch(addAliases: [value])),
                toast: String(localized: "Alias added", comment: "Toast")
            )
            if change != nil {
                editing = nil
                settle(project.key)
                return
            }
        }
        // Return can take the caret away.
        DispatchQueue.main.async { fieldFocused = editing?.key }
    }

    /// "New group…": the group and the move are one change, so one Undo takes both back.
    private func commitGroup(_ project: ProjectEntry) {
        guard let taxonomy else { return }
        switch ProjectNaming.newGroup(draft, for: project, in: taxonomy) {
        case .empty:
            shakes[Self.fieldKey(project.key), default: 0] += 1
        case .already:
            editing = nil
            lightUp(project.key)
        case let .move(group):
            editing = nil
            move(project, to: group)
        case let .create(operation, name):
            editing = nil
            if edit(project.key, operation, toast: L10n.format("Moved %@ to %@, a new group", project.name, name)) != nil {
                reveal(project.key)
            }
        }
    }

    private func removeAlias(_ alias: String, from project: ProjectEntry) {
        if edit(project.key, .updateProject(key: project.key, ProjectPatch(removeAliases: [alias])), toast: L10n.format("Removed the alias “%@” from %@", alias, project.name)) != nil {
            settle(project.key)
        }
    }

    /// Takes the project out at once; its toast offers Undo. Refused, with Merge into offered, while
    /// stretches are filed under it by hand.
    private func delete(_ project: ProjectEntry) {
        merging = nil
        edit(project.key, .forgetProject(key: project.key), toast: L10n.format("Deleted %@", project.name))
    }

    private func move(_ project: ProjectEntry, to group: ProjectGroup?) {
        let toast = group.map { L10n.format("Moved %@ to %@", project.name, $0.name) }
            ?? L10n.format("Took %@ out of its group", project.name)
        if edit(project.key, .setGroup(project: project.key, group: group?.key), toast: toast) != nil {
            reveal(project.key)
        }
    }

    private func archive(_ project: ProjectEntry) {
        if edit(project.key, .archive(project: project.key), toast: L10n.format("Archived %@", project.name)) != nil {
            reveal(project.key)
        }
    }

    private func revive(_ project: ProjectEntry) {
        if edit(project.key, .revive(project: project.key), toast: L10n.format("Revived %@", project.name)) != nil {
            reveal(project.key)
        }
    }

    private func removeRule(_ rule: CatalogRule, from project: ProjectEntry) {
        if edit(project.key, .dropRule(id: rule.id), toast: String(localized: "Rule removed", comment: "Toast")) != nil {
            settle(project.key)
        }
    }

    /// D7: Merge into asks first, under the row, with what moves.
    private func merge(_ project: ProjectEntry, into other: ProjectEntry) {
        let stretches = (try? model.projectCatalog?.stretchesFiled(under: project.key)) ?? 0
        refusal = nil
        merging = PendingMerge(
            source: project, target: other,
            question: ProjectsCopy.mergeQuestion(
                source: project.name, target: other.name, stretches: stretches, aliases: project.distinctAliases.count)
        )
        see(Self.rowID(project.key))
    }

    private func confirmMerge(_ pending: PendingMerge) {
        merging = nil
        let toast = L10n.format("Merged %@ into %@", pending.source.name, pending.target.name)
        if edit(pending.source.key, .merge(source: pending.source.key, into: pending.target.key), toast: toast) != nil {
            reveal(pending.target.key)
            model.settingsAnnounce(toast)
        }
    }

    private func beginAdding() {
        cancelEditing()
        refusal = nil
        let groups = taxonomy?.groupList ?? []
        // It goes in the group you are looking at; with none, or several found, in the first one in use.
        if let inView = tree.inView(open: openGroup, finding: query) {
            adding = NewProject(group: inView.group?.key)
        } else {
            adding = NewProject(group: (groups.first { $0.enabled } ?? groups.first)?.key)
        }
        see(Self.newRowKey)
    }

    private func cancelNew() {
        adding = nil
        if refusal?.key == Self.newRowKey { refusal = nil }
    }

    private func commitNew() {
        guard let new = adding else { return }
        let name = new.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            shakes[Self.newRowKey, default: 0] += 1
            return
        }
        let entry = ProjectEntry(key: "", name: name, group: new.group)
        guard edit(Self.newRowKey, .createProject(entry), toast: L10n.format("Added %@", name)) != nil else { return }
        adding = nil
        // The new row is in the tree now (a new project counts as seen today); light it.
        if let key = taxonomy?.projectList.first(where: { $0.matches(name) })?.key {
            reveal(key)
        }
    }

    /// Runs one edit as you; a refusal lands on `key`'s row, shaking it, in the sentence Settings
    /// uses. A change that went through toasts with Undo. Returns its log line.
    @discardableResult
    private func edit(_ key: String, _ operation: CatalogOperation, toast: String) -> CatalogChange? {
        guard let editor = model.catalogEditor else { return nil }
        problem = nil
        let names = names
        do {
            let change = try editor.apply(operation, actor: .user)
            changed()
            // Id 0: the catalog was already that way, so no line was written. Say so on the row.
            guard change.id != 0 else {
                refuse(key, ProjectsCopy.nothingChanged)
                return nil
            }
            refusal = nil
            model.settingsToast(toast) { undo(change.id, key: key) }
            return change
        } catch {
            changed()
            refuse(key, ProjectsCopy.sentence(for: error, names: names), fix: ProjectsCopy.fix(for: error))
            return nil
        }
    }

    /// A refusal on `key`'s row, which shakes, or under the list when that row is gone.
    private func refuse(_ key: String, _ sentence: String, fix: ProjectsCopy.Fix? = nil) {
        guard isShown(key) else {
            problem = sentence
            return
        }
        refusal = Refusal(key: key, sentence: sentence, fix: fix)
        shakes[key, default: 0] += 1
    }

    /// The toast's Undo: the same `CatalogEditor.undo` What changed runs. A refusal brings the
    /// project's row on screen and lands on it, or under the list when the project is gone. False
    /// when it was refused, which VoiceOver hears here.
    private func undo(_ id: Int64, key: String) -> Bool {
        guard let editor = model.catalogEditor else { return false }
        let names = names
        do {
            try editor.undo(id, actor: .user)
            changed()
            if let group = tree.sections.first(where: { Self.groupKey($0.id) == key }) {
                reveal(group: group.id)
            } else {
                reveal(key)
            }
            return true
        } catch {
            changed()
            let sentence = ProjectsCopy.sentence(for: error, names: names)
            model.settingsAnnounce(sentence)
            if tree.section(holding: key) != nil {
                reveal(key, refused: true)
                refusal = Refusal(key: key, sentence: sentence, fix: ProjectsCopy.fix(for: error))
            } else {
                problem = sentence
            }
            return false
        }
    }

    /// A row that comes back or moves is drawn first, then lit, or its flash would have nothing to
    /// change from.
    private func lightUp(_ key: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            flashes[key, default: 0] += 1
        }
    }

    /// Lights the row an edit changed, or shows where it went when Find no longer matches it.
    private func settle(_ key: String) {
        if isFound(key) { lightUp(key) } else { reveal(key) }
    }

    /// "Show it": the row that already has the name, scrolled to and lit for a moment.
    private func show(_ key: String) {
        refusal = nil
        renaming = nil
        editing = nil
        reveal(key)
    }

    /// Whether `key`'s row is in what Find shows, or nothing is being found.
    private func isFound(_ key: String) -> Bool {
        !isFinding || tree.finding(query).contains { $0.rows.contains { $0.id == key } }
    }

    /// Opens the group holding a project, and its quiet rows when it is one of them, then (UX 61)
    /// scrolls to the row once it is drawn and lights it when the page has landed, so the light is
    /// never spent off screen. A row already in view does not move the page, and one Find is
    /// showing stays where it is found. A `refused` one shakes instead.
    private func reveal(_ key: String, refused: Bool = false) {
        guard let section = tree.section(holding: key) else { return }
        if !isFound(key) { query = "" }
        openGroup = section.id
        if section.quiet.contains(where: { $0.id == key }) { unfolded.insert(section.id) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            scrollTo(Self.rowID(key), anchor: nil)
            try? await Task.sleep(for: reduceMotion ? SettingsLight.afterJump : SettingsLight.afterScroll)
            // The groups have finished folding by now, so this lands where the first was headed.
            scrollTo(Self.rowID(key), anchor: nil)
            if refused { shakes[key, default: 0] += 1 } else { flashes[key, default: 0] += 1 }
        }
    }

    /// Opens a group and brings it into view, unless Find already shows it.
    private func reveal(group id: String) {
        if isFinding, isShown(Self.groupKey(id)) { return }
        guard let section = tree.sections.first(where: { $0.id == id }) else { return }
        query = ""
        openGroup = section.id
        see(group: section)
    }

    private var names: [String: String] {
        taxonomy.map { CatalogChangeLines.Names($0).all } ?? [:]
    }

    private func changed(keepingField: Bool = false) {
        reload(keepingField: keepingField)
        revision += 1
    }

    private static let cameBack = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)

    private func refreshed(_: Notification) { changed(keepingField: true) }

    /// `keepingField` follows a project that was moved elsewhere while a field was open under it,
    /// so what was typed is not lost.
    private func reload(keepingField: Bool = false) {
        // The file as it is now: an edit it just refused was judged by the file, not by the store's copy.
        model.taxonomy?.refresh()
        taxonomy = model.taxonomy?.current
        let today = DayBoundaries.dayString(Date())
        let settings = LifecycleSettings(config: model.config)
        tree = taxonomy.map { ProjectsTree.build($0, today: today, settings: settings) }
            ?? ProjectsTree(sections: [])
        if keepingField, !isFinding, let key = editing?.key, !isShown(key), let section = tree.section(holding: key) {
            openGroup = section.id
            if section.quiet.contains(where: { $0.id == key }) { unfolded.insert(section.id) }
        }
        dropHidden()
    }

    private func learn() {
        guard let catalog = model.projectCatalog else { return }
        learning = true
        problem = nil
        let today = DayBoundaries.dayString(Date())
        Task {
            // A week of screenshots is read from the database: off the main thread, so Settings
            // and the menu keep drawing while it runs.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<ProjectCatalog.Change, Error> in
                // #51: learning by hand adds spellings and creates nothing new. With a plan the
                // curator creates projects, behind its bar and its change log; without one, nothing
                // does. #52: each spelling is a line by you in What changed.
                Result { try catalog.learn(upTo: today, mode: .aliasesOnly, actor: .user) }
            }.value
            switch result {
            case .success(let change):
                let names = change.addedProjects.map(\.name)
                let spellings = change.addedAliases.values.reduce(0) { $0 + $1.count }
                if change.isEmpty {
                    learned = String(localized: "Nothing new since the last look.", comment: "Label")
                } else if names.isEmpty {
                    learned = L10n.plural(count: spellings, one: "Found %lld new alias", other: "Found %lld new aliases")
                } else {
                    learned = L10n.format("Found %@", ListFormatter.localizedString(byJoining: names))
                }
            case .failure(let error):
                problem = ProjectsCopy.sentence(for: error, names: [:])
            }
            learning = false
            changed()
        }
    }
}

/// UX 37: a name you click and type over. Return saves, Esc leaves it as it was, and clicking
/// elsewhere saves it if it can be saved. A name that cannot be is refused by the caller, and the
/// field stays open.
private struct InlineName: View {
    let name: String
    let prompt: String
    /// The name with what Find matched marked in it; nil to draw it plain.
    var label: Text?
    @Binding var isEditing: Bool
    /// Shakes this name alone; a project's row shakes as a whole.
    let shakes: Int
    let verdict: (String) -> ProjectNaming.Verdict
    let save: (String) -> Void
    let refused: (ProjectNaming.Verdict, String) -> Void
    /// The pointer came onto the name, or left it.
    var hovering: (Bool) -> Void = { _ in }

    @State private var draft = ""
    @State private var hovered = false
    /// Return on a refused name can take the caret away for a moment; that is not leaving.
    @State private var holding = false
    /// Return was refused and the name has not changed since: its line and its buttons stay up.
    @State private var wasRefused = false
    /// This edit has been saved or dropped, so nothing is left to do when the field goes.
    @State private var settled = false
    @State private var clicks: Any?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: ReaderTheme.Radius.field) }

    var body: some View {
        Group {
            if isEditing {
                TextField(prompt, text: $draft)
                    .textFieldStyle(.plain)
                    .foregroundStyle(ReaderTheme.text)
                    .focused($focused)
                    .frame(width: 226)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(box.fill(ReaderTheme.field))
                    .overlay(box.strokeBorder(ReaderTheme.accent, lineWidth: 1.5))
                    .onSubmit(submit)
                    .onExitCommand(perform: cancel)
                    // UX 6: and with the caret elsewhere, Esc still drops this edit before it leaves the page.
                    .settingsEscapeLayer(close: cancel)
                    .onAppear {
                        draft = name
                        settled = false
                        wasRefused = false
                        // Next turn, once the field is in the window.
                        DispatchQueue.main.async { focused = true }
                        watchClicks()
                    }
                    .onDisappear(perform: stopWatching)
                    .pointerBackAfterTyping()
                    .onChange(of: draft) { _, _ in wasRefused = false }
                    // Renamed elsewhere before anything was typed: the field follows, so leaving it
                    // does not put the old name back.
                    .onChange(of: name) { was, now in if draft == was { draft = now } }
                    .onChange(of: focused) { was, now in if was, !now { left() } }
            } else {
                (label ?? Text(name))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(box.fill(ReaderTheme.active).opacity(hovered ? 0.5 : 0))
                    .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
                    .contentShape(Rectangle())
                    .onHover {
                        hovered = $0
                        hovering($0)
                    }
                    .onDisappear { hovering(false) }
                    .textCursor()
                    .onTapGesture {
                        hovered = false
                        isEditing = true
                    }
                    .accessibilityAction(named: Text(String(localized: "Rename", comment: "VoiceOver action"))) { isEditing = true }
            }
        }
        // The wash and the field reach past the name, which stays where it was.
        .padding(.horizontal, -7)
        .padding(.vertical, -3)
        .settingsShake(shakes, reduceMotion: reduceMotion)
        // Another name opened over this one: the field goes without losing the caret first.
        .onChange(of: isEditing) { _, open in
            guard !open, !settled else { return }
            settled = true
            if case let .save(value) = verdict(draft) { save(value) }
        }
    }

    /// A click on an empty part of the page leaves the caret where it is, so a click anywhere
    /// outside the field ends the edit here. It still does what it was for.
    private func watchClicks() {
        stopWatching()
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            // An Undo on show takes back what it says, not the name this would save first.
            guard !wasRefused, !SettingsToastView.isOnUndo, let editor = event.window?.firstResponder as? NSTextView else { return event }
            let box: NSView = editor.superview ?? editor
            let point = box.convert(event.locationInWindow, from: nil)
            if !box.bounds.insetBy(dx: -8, dy: -4).contains(point) {
                DispatchQueue.main.async { focused = false }
            }
            return event
        }
    }

    private func stopWatching() {
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
    }

    private func cancel() {
        settled = true
        isEditing = false
    }

    private func submit() {
        let result = verdict(draft)
        switch result {
        case .same:
            settled = true
            isEditing = false
        case let .save(value):
            settled = true
            isEditing = false
            save(value)
        case .empty, .taken:
            holding = true
            wasRefused = true
            refused(result, draft)
            DispatchQueue.main.async {
                focused = true
                holding = false
            }
        }
    }

    private func left() {
        guard isEditing, !holding else { return }
        settled = true
        isEditing = false
        if case let .save(value) = verdict(draft) { save(value) }
    }
}

/// The new project's name, its group and its two buttons on one line. The name, first of them, gives
/// up width before anything else; when that is not enough, what does not fit goes on the next line.
private struct NewProjectLine: Layout {
    private static let gap: CGFloat = 10
    private static let name: ClosedRange<CGFloat> = 110...220

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(in: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(in: bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        guard let first = subviews.first else { return [] }
        let others = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
        // The name shares its line with as many of the others as leave it its least width.
        var beside: CGFloat = 0
        for size in others {
            guard beside + Self.gap + size.width + Self.name.lowerBound <= width else { break }
            beside += Self.gap + size.width
        }
        let name = min(max(width - beside, Self.name.lowerBound), Self.name.upperBound)
        let field = first.sizeThatFits(ProposedViewSize(width: name, height: nil))
        var frames: [CGRect] = []
        var (x, y, line): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        for size in [CGSize(width: name, height: field.height)] + others {
            if x > 0, x + size.width > width + 0.5 { (x, y, line) = (0, y + line + Self.gap, 0) }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + Self.gap
            line = max(line, size.height)
        }
        // Centred on their own line.
        return frames.map { frame in
            let tallest = frames.filter { $0.minY == frame.minY }.map(\.height).max() ?? frame.height
            return frame.offsetBy(dx: 0, dy: (tallest - frame.height) / 2)
        }
    }
}

extension View {
    /// What `settingsScrollTo` brings into view under `id`: this view with some room around it, so
    /// it never lands flush against the page's edge.
    fileprivate func scrollTarget(_ id: String, above: CGFloat = 0, below: CGFloat = 0) -> some View {
        background(Color.clear.id(id).padding(.top, -above).padding(.bottom, -below).accessibilityHidden(true))
    }

    /// The text cursor over a name that can be typed over (macOS 15 and later).
    @ViewBuilder
    fileprivate func textCursor() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.horizontalText)
        } else {
            self
        }
    }
}
