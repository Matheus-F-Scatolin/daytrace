import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorklensCore

/// Settings → Privacy (#286): what leaves this Mac (open, at the top, F2), one "Never look at"
/// list, what Daytrace keeps, and deleting.
///
/// From the old window: the Privacy pane and its three `BlocklistSection`s, folded into one mixed
/// list with a type chip per row. The shortcuts went to General; the key names that used to be
/// the footer are gone.
struct PrivacySection: View {
    @ObservedObject var model: AppModel
    @State private var eraseFrom = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var eraseTo = Date()
    /// The inline confirm, while it is up: what it deletes and the count it was asked with.
    @State private var confirming: PendingDelete?
    /// Which chip is lit: a quick stretch, or Choose days… with its pickers open.
    @State private var choice: DeleteChoice?
    /// The count the confirm shows while it rolls down once the erase is done.
    @State private var shownCount: Int?
    @State private var deleting = false
    /// The erase has taken more than a moment, so its button spins.
    @State private var spinning = false
    /// The erase came back with an error: the confirm stays, says so and offers Try again.
    @State private var eraseFailed = false
    /// A shorter history picked but not saved: how many days, and what they would delete.
    @State private var shorter: (days: Int, cut: HistoryCut)?
    @State private var eraseLine: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastErase: String?
    /// Privacy B: whether What leaves this Mac's Details list is open.
    @State private var leavesOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            leaves
            NeverLookAtList(model: model)
            keeps
            delete
        }
        .onAppear { lastErase = formattedLastErase() }
        .onChange(of: deleting) { _, now in SettingsEscapeHold.isHeld = now }
        .onDisappear { SettingsEscapeHold.isHeld = false }
        // An erase ends in a `.done` notice, and that is the moment the last-deleted line changes.
        .onChange(of: model.state.notices.first?.id) { _, _ in lastErase = formattedLastErase() }
    }

    // MARK: What Daytrace keeps

    private var keeps: some View {
        SettingsGroup(String(localized: "What Daytrace keeps", comment: "Settings group")) {
            ConfigSwitchRow(
                model: model, key: "DELETE_SCREENSHOTS_AFTER_DESCRIBE",
                title: String(localized: "Delete each screenshot once it is summarized", comment: "Setting"),
                detail: String(localized: "Only the one-sentence summary stays on your Mac.", comment: "Setting detail")
            )
            ConfigSwitchRow(
                model: model, key: "DELETE_SENSITIVE_SCREENSHOTS",
                title: String(localized: "Delete sensitive screenshots at once", comment: "Setting"),
                detail: String(localized: "Screenshots the summary flags as showing a password, a card or a private message.", comment: "Setting detail")
            )
            SettingsRow(
                String(localized: "Keep history for", comment: "Setting"),
                detail: model.config.retentionKeepReports
                    ? String(localized: "Timelines stay after the screenshots behind them are deleted.", comment: "Setting detail")
                    : String(localized: "Timelines older than this are deleted too.", comment: "Setting detail"),
                note: model.settingNote("RETENTION_DAYS")
            ) {
                SettingsMenu(
                    label: String(localized: "Keep history for", comment: "Setting"),
                    options: retentionChoices.map { ($0, Self.retentionName($0)) },
                    selection: model.config.retentionDays
                ) {
                    pickHistory($0)
                }
                .disabled(model.isSettingLocked("RETENTION_DAYS"))
            }
            if let shorter {
                SettingsConfirm(
                    question: shorter.cut.question(keepsTimelines: model.config.retentionKeepReports),
                    verb: L10n.format("Keep %@", Self.retentionName(shorter.days)),
                    cancel: { withAnimation(layout) { self.shorter = nil } }
                ) {
                    withAnimation(layout) { self.shorter = nil }
                    if saveHistory(shorter.days) { model.sweepNow(.history) }
                }
                .padding(.bottom, 12)
                .overlay(alignment: .bottom) { SettingsHairline() }
            }
        }
    }

    /// Keeping longer saves at once, and so does a shorter history nothing is older than. A
    /// shorter one that would delete something asks first, and until you answer the box keeps
    /// the old value: `false` tells the menu the pick was not saved.
    private func pickHistory(_ days: Int) -> Bool {
        withAnimation(layout) { shorter = nil }
        switch model.historyCut(days: days) {
        case .nothing: return saveHistory(days)
        case .unknown: return false
        case let .asks(cut):
            withAnimation(layout) { shorter = (days, cut) }
            return false
        }
    }

    private func saveHistory(_ days: Int) -> Bool {
        model.saveSetting("RETENTION_DAYS", String(days), as: String(localized: "Keep history for", comment: "Setting"))
    }

    private var retentionChoices: [Int] {
        let offered = [30, 90, 365, 0]
        let current = model.config.retentionDays
        return offered.contains(current) ? offered : ([current] + offered.dropLast()).sorted() + [0]
    }

    static func retentionName(_ days: Int) -> String {
        switch days {
        case 0: return String(localized: "Forever", comment: "Setting")
        case 365: return String(localized: "1 year", comment: "Setting")
        default: return L10n.plural(count: days, one: "%lld day", other: "%lld days")
        }
    }

    // MARK: Delete (F4)

    /// One click to the count-first confirm for the stretches deleted most (`QuickDelete`), and
    /// Choose days… for the date pickers. The confirm slides down from the chips on the accent
    /// wash; once the erase is done its count rolls down to nothing and the row's note says how
    /// much went. If it failed the question stays, says so, and offers Try again.
    private var delete: some View {
        SettingsGroup(String(localized: "Delete", comment: "Settings group")) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "Delete recent screenshots", comment: "Setting"))
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(ReaderTheme.text)
                    Text(eraseLine
                        ?? lastErase.map { L10n.format("Last deleted: %@", $0) }
                        ?? String(localized: "Screenshots, summaries and timeline for that stretch.", comment: "Setting detail"))
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: eraseLine ?? lastErase)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 6) {
                    ForEach(QuickDelete.allCases, id: \.self) { quick in
                        Button(quick.title) { ask(.quick(quick)) }
                            .buttonStyle(ChoiceChipStyle(isOn: choice == .quick(quick)))
                            .accessibilityAddTraits(choice == .quick(quick) ? .isSelected : [])
                    }
                    Button(String(localized: "Choose days…", comment: "Button")) { chooseDays() }
                        .buttonStyle(ChoiceChipStyle(isOn: choice == .days))
                        .accessibilityAddTraits(choice == .days ? .isSelected : [])
                }
                .disabled(deleting)
                .padding(.top, 10)
                if choice == .days {
                    HStack(spacing: 10) {
                        DatePicker(String(localized: "From", comment: "Date range"), selection: $eraseFrom, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.field)
                        Text("→").foregroundStyle(ReaderTheme.muted).accessibilityHidden(true)
                        DatePicker(String(localized: "To", comment: "Date range"), selection: $eraseTo, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.field)
                        Button(String(localized: "Delete…", comment: "Button")) { ask(.days) }
                            .buttonStyle(.settingsDanger)
                            .disabled(deleting)
                    }
                    .padding(.top, 10)
                    .settingsEscapeLayer { withAnimation(layout) { choice = nil } }
                    .settingsReveal(from: 8)
                }
                if let confirming {
                    SettingsConfirm(
                        question: eraseFailed
                            ? String(localized: "Couldn't finish deleting", comment: "Inline confirm")
                            : confirming.question(shownCount ?? confirming.count),
                        verb: eraseFailed
                            ? String(localized: "Try again", comment: "Button")
                            : String(localized: "Delete", comment: "Alert button"),
                        busy: deleting,
                        working: spinning,
                        cancel: { withAnimation(layout) { self.confirming = nil; choice = nil } }
                    ) {
                        confirm(confirming)
                    }
                    .contentTransition(eraseFailed || reduceMotion ? .opacity : .numericText(countsDown: true))
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(layout, value: choice)
            .animation(layout, value: confirming?.id)
        }
    }

    private var layout: Animation { Theme.Motion.animation(.layout, reduceMotion: reduceMotion) }

    private func chooseDays() {
        withAnimation(layout) {
            confirming = nil
            eraseFailed = false
            eraseLine = nil
            choice = choice == .days ? nil : .days
        }
    }

    /// The count the eraser will delete, over the same stretch, named before anything goes.
    private func ask(_ which: DeleteChoice) {
        eraseFailed = false
        switch which {
        case let .quick(quick):
            let now = Date()
            guard let count = model.eraseCount(quick, now: now) else { return }
            withAnimation(layout) {
                choice = .quick(quick)
                guard count > 0 else {
                    confirming = nil
                    eraseLine = quick.nothingToDelete
                    return
                }
                eraseLine = nil
                confirming = PendingDelete(count: count, kind: .quick(quick, now: now))
            }
        case .days:
            let from = min(eraseFrom, eraseTo)
            let to = max(eraseFrom, eraseTo)
            let fromDay = DayBoundaries.dayString(from)
            let toDay = DayBoundaries.dayString(to)
            guard let count = model.eraseCount(from: fromDay, to: toDay) else { return }
            withAnimation(layout) {
                guard count > 0 else {
                    confirming = nil
                    eraseLine = NeverLookAt.nothingToDelete(from: from, to: to)
                    return
                }
                eraseLine = nil
                confirming = PendingDelete(count: count, kind: .days(from: from, to: to, fromDay: fromDay, toDay: toDay))
            }
        }
    }

    /// Starts the erase and follows what really happens to it. A quick one just rolls the count
    /// down; one that takes longer than a moment spins in its button first.
    private func confirm(_ pending: PendingDelete) {
        deleting = true
        withAnimation(Theme.Motion.status(reduceMotion: reduceMotion)) { eraseFailed = false }
        let spinner = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            spinning = true
        }
        let finished: (Int?) -> Void = { deleted in
            spinner.cancel()
            spinning = false
            guard confirming?.id == pending.id else {
                deleting = false
                return
            }
            if let deleted {
                settle(pending, deleted: deleted)
            } else {
                deleting = false
                withAnimation(Theme.Motion.status(reduceMotion: reduceMotion)) { eraseFailed = true }
                model.settingsAnnounce(String(localized: "Couldn't finish deleting", comment: "Inline confirm"))
            }
        }
        switch pending.kind {
        case let .quick(quick, now): model.eraseQuick(quick, now: now, finished: finished)
        case let .days(_, _, fromDay, toDay):
            model.eraseDays(from: fromDay, to: toDay, confirmed: true, finished: finished)
        }
    }

    /// The erase is done: the count rolls to nothing, the question folds, and the row says how
    /// much went. A Try again that found no screenshots left says "Last deleted" instead.
    private func settle(_ pending: PendingDelete, deleted: Int) {
        Task { @MainActor in
            withAnimation(Theme.Motion.animation(.number, reduceMotion: reduceMotion)) {
                eraseFailed = false
                shownCount = 0
            }
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(layout) {
                confirming = nil
                choice = nil
                eraseLine = deleted > 0 ? pending.done(deleted) : nil
            }
            shownCount = nil
            deleting = false
            // The question that had VoiceOver's focus is gone, so the result is said.
            if let eraseLine { model.settingsAnnounce(eraseLine) }
        }
    }

    /// `7 Sep 2025 14:05 → 14:15`, in the user's own locale, or nil when nothing was deleted yet.
    private func formattedLastErase() -> String? {
        guard let record = (try? model.eraser?.lastErase()) ?? nil else { return nil }
        let locale = Locale.autoupdatingCurrent
        let timeZone = TimeZone.current
        let from = Format.dateWithYear(record.from, timeZone: timeZone, locale: locale)
            + " " + Format.clock(record.from, timeZone: timeZone, locale: locale)
        return "\(from) → \(Format.clock(record.to, timeZone: timeZone, locale: locale))"
    }

    // MARK: What leaves this Mac (#120, F2)

    /// Privacy B: one ordinary row at the top of the page, built from your order of ways to
    /// summarize: which service a screenshot goes to now, and when the others would see one.
    /// Details opens the full list of what leaves. The order is read when the page is shown;
    /// Connections edits it.
    private var leaves: some View {
        let order = SummaryProviders.effective(model.config)
        let headroom = model.config.subscriptionHeadroomPercent
        return SettingsGroup(String(localized: "What leaves this Mac", comment: "Settings group")) {
            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(
                    LeavesThisMac.headline(order: order),
                    detail: LeavesThisMac.subline(order: order, headroomPercent: headroom)
                ) {
                    leavesGlyph(order.first)
                } control: {
                    SettingsDisclosureButton(
                        title: String(localized: "Details", comment: "Privacy: opens the list of what leaves this Mac"),
                        isOpen: $leavesOpen,
                        accessibilityName: String(localized: "Details of what leaves this Mac", comment: "VoiceOver")
                    )
                }
                if leavesOpen {
                    // The row's own hairline sits over the first fact; one more closes the list.
                    leavesFacts(order: order, headroom: headroom)
                        .padding(.leading, 42)
                        .padding(.bottom, 14)
                        .overlay(alignment: .bottom) { SettingsHairline() }
                        .settingsReveal()
                }
            }
            .clipped()
        }
    }

    /// The service a screenshot goes to first, or your Mac when nothing is connected.
    private func leavesGlyph(_ first: SummaryProvider?) -> ConnectionGlyph {
        switch first {
        case .claude: ConnectionGlyph(brand: .claude)
        case .codex: ConnectionGlyph(brand: .openAI)
        case .gemini: ConnectionGlyph(brand: .gemini)
        case nil: ConnectionGlyph(systemName: "laptopcomputer")
        }
    }

    /// Everything that leaves, one fact a line, then where to read more and where to change it.
    private func leavesFacts(order: [SummaryProvider], headroom: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            fact(String(localized: "Summaries", comment: "Privacy fact label"),
                 LeavesThisMac.sentence(order: order, headroomPercent: headroom), line: false)
            fact(String(localized: "Update check", comment: "Privacy fact label"),
                 String(localized: "GitHub is asked for the newest version while automatic updates are on. Nothing about you goes with it.", comment: "Privacy fact"))
            fact(String(localized: "Sources you connect", comment: "Privacy fact label"),
                 String(localized: "Read from their own service. Nothing is sent back to them.", comment: "Privacy fact"))
            fact(String(localized: "Nothing else", comment: "Privacy fact label"),
                 String(localized: "No account, no analytics. Every file stays in your data folder.", comment: "Privacy fact"))
            HStack(spacing: 16) {
                Button(String(localized: "Read the privacy note", comment: "Button")) { model.openPrivacyDoc() }
                    .buttonStyle(.settingsLink)
                Button(String(localized: "Change the order on Connections", comment: "Button")) {
                    model.openSettings(.connections)
                }
                .buttonStyle(.settingsMutedLink)
            }
            .padding(.top, 8)
            .overlay(alignment: .top) { SettingsHairline() }
        }
    }

    private func fact(_ label: String, _ text: String, line: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(ReaderTheme.muted)
                .frame(width: 150, alignment: .leading)
            Text(text)
                .foregroundStyle(ReaderTheme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(ReaderTheme.Size.rowDetail)
        .lineSpacing(2)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { if line { SettingsHairline() } }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Delete's chips and confirm (F4)

private enum DeleteChoice: Equatable {
    case quick(QuickDelete)
    case days
}

/// The stretch the inline confirm is asking about, and the count it was asked with.
private struct PendingDelete {
    enum Kind {
        /// `now` is when it was counted, so what goes is what was counted.
        case quick(QuickDelete, now: Date)
        case days(from: Date, to: Date, fromDay: String, toDay: String)
    }

    let id = UUID()
    let count: Int
    let kind: Kind

    func done(_ count: Int) -> String {
        switch kind {
        case let .quick(quick, _): return quick.done(count: count)
        case .days: return QuickDelete.doneDays(count: count)
        }
    }

    func question(_ count: Int) -> String {
        switch kind {
        case let .quick(quick, _): return quick.question(count: count)
        case let .days(from, to, _, _): return NeverLookAt.deleteQuestion(count: count, from: from, to: to)
        }
    }
}

/// A choice chip: a quiet capsule that lifts to rail on hover and holds the accent wash while it
/// is the one chosen. Presses shrink a little, never under Reduce Motion.
private struct ChoiceChipStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChoiceChipBody(configuration: configuration, isOn: isOn)
    }
}

private struct ChoiceChipBody: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(ReaderTheme.Size.control)
            .foregroundStyle(isOn ? ReaderTheme.accentInk : ReaderTheme.text)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(Capsule().fill(isOn ? ReaderTheme.accentSoft : (hovered ? ReaderTheme.rail : ReaderTheme.canvas)))
            .overlay(Capsule().strokeBorder(isOn ? ReaderTheme.accent.opacity(0.45) : ReaderTheme.line))
            .contentShape(Capsule())
            .scaleEffect(Theme.Motion.pressScale(configuration.isPressed, reduceMotion: reduceMotion))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
            .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: isOn)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

// MARK: - A switch bound to one key

/// A row whose control is one boolean configuration key, saved at once, locked when a layer above
/// the settings file supplies it.
struct ConfigSwitchRow: View {
    @ObservedObject var model: AppModel
    let key: String
    let title: String
    var detail: String?

    var body: some View {
        SettingsRow(title, detail: detail, note: model.settingNote(key)) {
            SettingsSwitch(
                label: title,
                isOn: Binding(
                    get: { model.settingValue(key) == "true" },
                    set: { model.saveSetting(key, String($0), as: title, check: $0) }
                )
            )
            .disabled(model.isSettingLocked(key))
        }
    }
}

// MARK: - Never look at

/// The three blocklists as one list (#286), and one field that guesses as you type
/// (`NeverLookAt.guess`). Removing a row you added drops it; removing one `.env` or the built-ins
/// supplied leaves a struck-through row with Restore, which is the only way such an entry can
/// come off without editing that file.
///
/// F4: an app row shows the app's own icon, a site a globe and a window title a text glyph, so
/// the type reads at a glance. Hovering a row washes it and slides its remove control in. Typing
/// suggests up to four installed apps, with their icons; Return adds the highlighted one, or
/// what the field guessed when nothing matches. A new row slides in from the adder and flashes;
/// a removed one folds away. Reduce Motion keeps the fades and drops the slides.
struct NeverLookAtList: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @State private var problem: String?
    @State private var problemShakes = 0
    /// Every app in the Applications folders, by name, for the guess. Read once, off the main
    /// actor: a LaunchServices walk is not something `body` should do.
    @State private var installed: [NeverLookAt.App] = []
    /// Bundle identifier → the app's own name, for the rows.
    @State private var names: [String: String] = [:]
    /// App rows whose identifier no installed app answers to: drawn in the secondary colour,
    /// under a known name or the identifier, with the generic app icon.
    @State private var missing: Set<String> = []
    /// Bundle identifier → the app's icon, resolved off the main actor like the names.
    @State private var icons: [String: NSImage] = [:]
    @State private var highlighted = 0
    /// Esc hides the suggestions until the field changes again.
    @State private var suggestionsDismissed = false
    /// The row just added, lit for a moment.
    @State private var justAdded: String?
    @State private var flash = 0
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Entry: Identifiable {
        let list: Blocklist
        let row: BlocklistRow
        var id: String { "\(list.rawValue):\(row.value)" }
    }

    private var entries: [Entry] {
        [Blocklist.apps, .sites, .titles].flatMap { list in
            list.rows(config: model.config, overlay: model.blocklistOverlay, provenance: model.configProvenance)
                .map { Entry(list: list, row: $0) }
        }
    }

    private var removed: [(list: Blocklist, value: String)] {
        [Blocklist.apps, .sites, .titles].flatMap { list in
            model.blocklistOverlay.removals(from: list).map { (list, $0) }
        }
    }

    private var guess: NeverLookAt.Guess { NeverLookAt.guess(draft, apps: installed) }

    /// Up to four installed apps whose name has what you typed, those starting with it first,
    /// leaving out any already on the list.
    private var suggestions: [NeverLookAt.App] {
        guard !suggestionsDismissed else { return [] }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        let blocked = Set(Blocklist.apps.entries(in: model.config).map { $0.lowercased() })
        return NeverLookAt.suggestions(for: typed, in: installed, excluding: blocked)
    }

    var body: some View {
        let entries = self.entries
        let layout = Theme.Motion.animation(.layout, reduceMotion: reduceMotion)
        SettingsGroup(
            String(localized: "Never look at", comment: "Settings group"),
            note: String(localized: "Daytrace takes no screenshot and reads no text while any of these is in front.", comment: "Settings note"),
            trailing: {
                SettingsValueText(L10n.plural(count: entries.count, one: "%lld entry", other: "%lld entries"))
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: entries.count)
            }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    NeverLookAtRow(
                        title: title(entry.list, entry.row.value),
                        kind: NeverLookAt.chip(entry.list),
                        glyph: glyph(entry.list, entry.row.value),
                        help: entry.list == .apps ? entry.row.value : nil,
                        secondary: entry.list == .apps && missing.contains(entry.row.value),
                        remove: { remove(entry) }
                    )
                    .settingsFlash(justAdded == entry.id ? flash : 0)
                    .transition(Theme.Motion.transition(
                        .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity),
                        reduceMotion: reduceMotion))
                }
                ForEach(removed, id: \.value) { item in
                    removedRow(item.list, item.value)
                        .transition(.opacity)
                }
            }
            .clipped()
            .animation(layout, value: entries.map(\.id))
            .animation(layout, value: removed.map(\.value))
            adder
            if !suggestions.isEmpty {
                suggestionList
                    .transition(Theme.Motion.transition(.opacity.combined(with: .move(edge: .top)), reduceMotion: reduceMotion))
            }
            if let problem {
                Text(problem)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
        .animation(layout, value: suggestions.map(\.bundleID))
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: problem)
        .task { await loadApps() }
        .onChange(of: entries.map(\.id)) { _, _ in resolveNames() }
        .onChange(of: draft) { _, _ in
            highlighted = 0
            suggestionsDismissed = false
            if problem != nil { problem = nil }
        }
        .onChange(of: suggestions.map(\.bundleID)) { _, ids in resolveIcons(ids) }
    }

    private func title(_ list: Blocklist, _ value: String) -> String {
        list == .apps ? NeverLookAt.appTitle(bundleID: value, installedName: names[value]) : value
    }

    private func glyph(_ list: Blocklist, _ value: String) -> NeverLookAtGlyph {
        switch list {
        case .apps: return icons[value].map(NeverLookAtGlyph.icon) ?? .symbol("app.dashed")
        case .sites: return .symbol("globe")
        case .titles: return .symbol("text.alignleft")
        }
    }

    /// D7: the row folds away and the toast offers Undo for five seconds, which puts the entry
    /// back: an entry of yours is added again, one `.env` or the built-ins supplied is restored.
    private func remove(_ entry: Entry) {
        let name = title(entry.list, entry.row.value)
        let list = entry.list
        let value = entry.row.value
        // An entry of yours goes back where it stood, not to the foot of the list.
        let position = model.blocklistOverlay.position(of: value, in: list)
        act {
            try model.unblock(value, in: list)
            model.settingsToast(L10n.format("Took %@ off Never look at", name)) { [model] in
                do {
                    let key = list.canonical(value)
                    if model.blocklistOverlay.removals(from: list).contains(where: { list.canonical($0) == key }) {
                        try model.restoreBlock(value, in: list)
                    } else {
                        try model.block(value, in: list, at: position)
                    }
                    return true
                } catch {
                    model.settingsToast(String(localized: "Daytrace could not put it back. Add it again below.", comment: "Toast"))
                    return false
                }
            }
        }
    }

    /// An entry you took off a list something else supplies, kept so nothing looks lost.
    private func removedRow(_ list: Blocklist, _ value: String) -> some View {
        HStack(spacing: 10) {
            NeverLookAtGlyphView(glyph: glyph(list, value))
                .opacity(0.5)
            Text(title(list, value))
                .font(ReaderTheme.Size.rowTitle)
                .strikethrough()
                .foregroundStyle(ReaderTheme.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(String(localized: "Restore", comment: "Button")) {
                act {
                    try model.restoreBlock(value, in: list)
                    model.settingsToast(SettingsCopy.saved(String(localized: "Never look at", comment: "Settings group")))
                }
            }
            .buttonStyle(.settingsMutedLink)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    private var adder: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.faint)
                .accessibilityHidden(true)
            ZStack {
                SettingsChip(text: NeverLookAt.chip(guessedList))
                    .id(guessedList)
                    .transition(Theme.Motion.transition(
                        .asymmetric(insertion: .push(from: .bottom), removal: .push(from: .bottom)),
                        reduceMotion: reduceMotion))
            }
            .clipped()
            .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: guessedList)
            .accessibilityLabel(L10n.format("Adds as: %@", NeverLookAt.chip(guessedList)))
            TextField(String(localized: "Add an app, a site or a window title", comment: "Placeholder"), text: $draft)
                .textFieldStyle(.plain)
                .font(ReaderTheme.Size.control)
                .focused($fieldFocused)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                // Only while suggestions show: otherwise Esc keeps closing Settings.
                .onExitCommand(perform: suggestions.isEmpty ? nil : { suggestionsDismissed = true })
            Button(String(localized: "Add", comment: "Button"), action: submit)
                .buttonStyle(.settings)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(String(localized: "Choose an app…", comment: "Button"), action: chooseApp)
                .buttonStyle(.settings)
        }
        .padding(.vertical, 10)
        .settingsShake(problemShakes, reduceMotion: reduceMotion)
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    /// What the chip in the field says: App while an installed app is suggested, else the guess.
    private var guessedList: Blocklist { suggestions.isEmpty ? guess.list : .apps }

    private var suggestionList: some View {
        let shown = suggestions
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.bundleID) { index, app in
                Button { add(app) } label: {
                    HStack(spacing: 10) {
                        NeverLookAtGlyphView(glyph: icons[app.bundleID].map(NeverLookAtGlyph.icon) ?? .symbol("app.dashed"), size: 16)
                        Text(app.name)
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if index == highlighted {
                            Text("↩")
                                .font(ReaderTheme.Size.small)
                                .foregroundStyle(ReaderTheme.faint)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                            .fill(index == highlighted ? ReaderTheme.active : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { highlighted = index } }
                .accessibilityAddTraits(index == highlighted ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.list))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).strokeBorder(ReaderTheme.line))
        .padding(.top, 6)
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: highlighted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Installed apps", comment: "VoiceOver"))
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let count = suggestions.count
        guard count > 0 else { return .ignored }
        highlighted = (highlighted + step + count) % count
        return .handled
    }

    /// Return: the highlighted suggestion when there is one, else what the field guessed.
    private func submit() {
        let shown = suggestions
        if !shown.isEmpty {
            add(shown[min(highlighted, shown.count - 1)])
        } else {
            add()
        }
    }

    private func add(_ app: NeverLookAt.App) {
        commit(NeverLookAt.Guess(list: .apps, value: app.bundleID, appName: app.name), name: app.name)
    }

    private func add() {
        let guess = self.guess
        guard !guess.value.isEmpty else { return }
        commit(guess, name: guess.appName ?? guess.value)
    }

    private func commit(_ guess: NeverLookAt.Guess, name: String) {
        let ok = act {
            try model.block(guess.value, in: guess.list)
            model.settingsToast(SettingsCopy.saved(String(localized: "Never look at", comment: "Settings group")))
        }
        if ok {
            draft = ""
            light("\(guess.list.rawValue):\(guess.value)")
            fieldFocused = true
        }
    }

    private func light(_ id: String) {
        justAdded = id
        flash += 1
    }

    /// `/Applications`, one app, and its identifier read straight out of the bundle.
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Pick an app Daytrace should never look at.", comment: "Open panel")
        panel.prompt = String(localized: "Never look at", comment: "Open panel")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let identifier = Bundle(url: url)?.bundleIdentifier else {
            problem = L10n.format("%@ has no bundle identifier, so Daytrace has nothing to match on.", url.lastPathComponent)
            problemShakes += 1
            return
        }
        let name = NeverLookAt.appTitle(bundleID: identifier, installedName: FileManager.default.displayName(atPath: url.path))
        let ok = act {
            try model.block(identifier, in: .apps)
            model.settingsToast(L10n.format("Chose %@ · Saved", name))
        }
        if ok { light("\(Blocklist.apps.rawValue):\(identifier)") }
    }

    /// Every edit reports its own failure where it happened, under the adder: a list that
    /// silently refuses an entry is worse than no list. Only the list is logged, never the entry
    /// (`AppModel.block`).
    @discardableResult
    private func act(_ change: () throws -> Void) -> Bool {
        defer { resolveNames() }
        do {
            try change()
            problem = nil
            return true
        } catch let error as BlocklistError {
            problem = error.description
        } catch {
            problem = String(localized: "Daytrace could not save that change. Try again, or reload Settings.", comment: "Label")
        }
        problemShakes += 1
        return false
    }

    private func resolveNames() {
        var found: [String: String] = [:]
        var ids: [String] = []
        for entry in entries where entry.list == .apps { ids.append(entry.row.value) }
        for (list, value) in removed where list == .apps { ids.append(value) }
        var absent: Set<String> = []
        for id in ids {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                found[id] = FileManager.default.displayName(atPath: url.path)
            } else {
                absent.insert(id)
            }
        }
        names = found
        missing = absent
        resolveIcons(ids)
    }

    /// The icons not yet cached, looked up off the main actor and added when they arrive.
    private func resolveIcons(_ ids: [String]) {
        let wanted = ids.filter { icons[$0] == nil }
        guard !wanted.isEmpty else { return }
        Task {
            let found = await Task.detached(priority: .utility) { NeverLookAtList.lookUpIcons(wanted) }.value
            for (id, icon) in found.icons { icons[id] = icon }
        }
    }

    nonisolated private static func lookUpIcons(_ ids: [String]) -> AppIcons {
        var icons: [String: NSImage] = [:]
        for id in ids {
            // An app not installed here gets the generic app icon rather than an empty outline.
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? (NSWorkspace.shared.icon(for: .application).copy() as? NSImage ?? NSImage())
            icon.size = NSSize(width: 36, height: 36)
            icons[id] = icon
        }
        return AppIcons(icons: icons)
    }

    private func loadApps() async {
        resolveNames()
        installed = await Task.detached(priority: .utility) { NeverLookAtList.scanApplications() }.value
    }

    /// The `.app` bundles in the three Applications folders and Utilities, one level deep.
    nonisolated static func scanApplications() -> [NeverLookAt.App] {
        let manager = FileManager.default
        let folders = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        var apps: [NeverLookAt.App] = []
        for folder in folders {
            let items = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in items where url.pathExtension == "app" {
                guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
                apps.append(NeverLookAt.App(name: url.deletingPathExtension().lastPathComponent, bundleID: id))
            }
        }
        return apps
    }
}

/// Icons handed back from the lookup task. `NSImage` is not `Sendable`; these are fresh copies
/// nothing else holds, read only on the main actor once they arrive.
private struct AppIcons: @unchecked Sendable {
    let icons: [String: NSImage]
}

private enum NeverLookAtGlyph {
    case icon(NSImage)
    case symbol(String)
}

private struct NeverLookAtGlyphView: View {
    let glyph: NeverLookAtGlyph
    var size: CGFloat = 18

    var body: some View {
        Group {
            switch glyph {
            case let .icon(image):
                Image(nsImage: image).resizable().interpolation(.high)
            case let .symbol(name):
                Image(systemName: name)
                    .resizable()
                    .scaledToFit()
                    .padding(size / 7)
                    .foregroundStyle(ReaderTheme.muted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One entry: its glyph, its name, what kind it is, and a remove control that slides in on hover
/// (it is always there for the keyboard and VoiceOver; only the pointer has to find it).
private struct NeverLookAtRow: View {
    let title: String
    let kind: String
    let glyph: NeverLookAtGlyph
    let help: String?
    /// An app that is not installed here: its name in the secondary colour.
    var secondary = false
    let remove: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            NeverLookAtGlyphView(glyph: glyph)
            Text(title)
                .font(ReaderTheme.Size.rowTitle)
                .foregroundStyle(secondary ? AnyShapeStyle(ReaderTheme.muted) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(help ?? "")
            Spacer(minLength: 0)
            Text(kind)
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.faint)
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(ReaderTheme.Size.small)
                    .foregroundStyle(hovered ? ReaderTheme.muted : ReaderTheme.faint)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1 : 0.001)
            .offset(x: hovered || reduceMotion ? 0 : 4)
            .accessibilityLabel(L10n.format("Remove %@", title))
            .help(String(localized: "Look at it again", comment: "Tooltip"))
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                .fill(ReaderTheme.rail)
                .opacity(hovered ? 1 : 0)
        )
        .padding(.horizontal, -6)
        .overlay(alignment: .bottom) { SettingsHairline() }
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.format("%@, %@", title, kind))
        .accessibilityAction(named: L10n.format("Remove %@", title), remove)
    }
}
