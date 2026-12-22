import AppKit
import SwiftUI
import WorklensCore

/// The pieces of Settings → Projects: a group's row, a project's row with its alias chips, and the
/// find field in the heading.

// MARK: - Group

/// One group: its name, how many projects it shows and a chevron. A click anywhere on the row but
/// an open group's name opens or closes it.
struct ProjectGroupRow<Name: View>: View {
    let title: String
    let count: Int
    let isOpen: Bool
    /// While something is being found every group stays open, so the row does nothing.
    var isFixed = false
    /// The pointer is on the name, which answers a click itself.
    var isOnName = false
    /// The name is being typed over.
    var isRenaming = false
    /// Nil for the projects in no group.
    var rename: (() -> Void)?
    let toggle: () -> Void
    @ViewBuilder var name: Name

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let washed = hovered && !isFixed && !isOnName && !isRenaming
        ZStack {
            Button(action: toggle) {
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.row)
                    .fill(ReaderTheme.active.opacity(washed ? 0.5 : 0))
                    .padding(.vertical, 3)
                    .padding(.horizontal, -10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StillButtonStyle())
            .animation(Theme.Motion.wash(entering: washed, reduceMotion: reduceMotion), value: washed)
            .disabled(isFixed)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                if let rename { Button(String(localized: "Rename", comment: "VoiceOver action"), action: rename) }
            }
            HStack(spacing: 12) {
                name
                    .fontWeight(isOpen ? .medium : .regular)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isRenaming)
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                Text(Format.count(count, locale: .autoupdatingCurrent))
                    .font(ReaderTheme.Size.control)
                    .monospacedDigit()
                    .opacity(isOpen ? 0 : 1)
                    // Gone before the chevron has finished turning.
                    .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: isOpen)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Image(systemName: "chevron.right")
                    .font(ReaderTheme.Size.small)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .font(ReaderTheme.Size.rowTitle)
            .foregroundStyle(ReaderTheme.faint)
        }
        .frame(height: 44)
        .rowHover($hovered, isRenaming: isRenaming)
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout), value: isOpen)
    }

    private var value: String {
        let state = isOpen
            ? String(localized: "Expanded", comment: "VoiceOver value") : String(localized: "Collapsed", comment: "VoiceOver value")
        return "\(state), \(L10n.plural(count: count, one: "%lld project", other: "%lld projects"))"
    }
}

private extension View {
    /// The pointer is on the row. A name's field opens under the pointer and the row never hears it
    /// leave, so the end of a rename clears this and the next move over the row sets it again.
    func rowHover(_ hovered: Binding<Bool>, isRenaming: Bool) -> some View {
        onContinuousHover { phase in
            if case .active = phase { hovered.wrappedValue = true } else { hovered.wrappedValue = false }
        }
        .onChange(of: isRenaming) { _, renaming in if !renaming { hovered.wrappedValue = false } }
    }
}

// MARK: - Project

/// One project: its name, its status when that is out of the ordinary, and the aliases and the
/// menu, which show while the pointer or the keyboard is on the row or the menu is open. They are
/// never quite gone, so the keyboard and VoiceOver reach them at any time.
struct ProjectRow<Name: View, Actions: View>: View {
    let row: ProjectsTree.Row
    /// The typed letters are in these aliases, so the chips stay on show, these first.
    var found: [String] = []
    var query = ""
    /// The name is being typed over.
    var isRenaming = false
    let removeAlias: (String) -> Void
    @ViewBuilder var name: Name
    @ViewBuilder var actions: Actions

    @State private var hovered = false
    @State private var menuOpen = false
    @FocusState private var focus: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var menuFocus: String { "\u{1}menu" }

    var body: some View {
        let shows = hovered || menuOpen || focus != nil
        let project = row.project
        HStack(spacing: 12) {
            HStack(spacing: 14) {
                name
                    .font(ReaderTheme.Size.rowTitle)
                    .foregroundStyle(row.isOff ? ReaderTheme.muted : ReaderTheme.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !project.distinctAliases.isEmpty {
                    chips(found + project.distinctAliases.filter { !found.contains($0) })
                        .opacity(shows || !found.isEmpty ? 1 : 0.001)
                }
            }
            Spacer(minLength: 0)
            if row.status != .active { SettingsValueText(row.status.word) }
            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(ReaderTheme.muted)
                    // On the image: the menu's button takes its name from its label, not from the menu.
                    .accessibilityLabel(L10n.format("More for %@", project.name))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .focused($focus, equals: Self.menuFocus)
            .opacity(shows ? 1 : 0.001)
        }
        .animation(Theme.Motion.wash(entering: shows, reduceMotion: reduceMotion), value: shows)
        .padding(.leading, 18)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .rowHover($hovered, isRenaming: isRenaming)
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            if hovered || focus == Self.menuFocus { menuOpen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            menuOpen = false
        }
    }

    /// The aliases on the name's line. The ones with no room left wait in a "+2" menu.
    private func chips(_ aliases: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach((0...min(aliases.count, 8)).reversed(), id: \.self) { shown in
                HStack(spacing: 4) {
                    ForEach(aliases.prefix(shown), id: \.self) { alias in
                        AliasChip(alias: alias, query: query, focus: $focus) { removeAlias(alias) }
                            .transition(.opacity)
                    }
                    if shown < aliases.count { more(Array(aliases.dropFirst(shown))) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("also %@", aliases.joined(separator: ", ")))
        .accessibilityActions {
            ForEach(aliases, id: \.self) { alias in
                Button(L10n.format("Remove the alias %@", alias)) { removeAlias(alias) }
            }
        }
    }

    private func more(_ aliases: [String]) -> some View {
        Menu {
            ForEach(aliases, id: \.self) { alias in
                Button(L10n.format("Remove the alias %@", alias)) { removeAlias(alias) }
            }
        } label: {
            Text(verbatim: "+\(aliases.count)")
                .font(ReaderTheme.Size.chip)
                .foregroundStyle(ReaderTheme.muted)
        }
        .menuStyle(.button)
        .buttonStyle(StillButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .aliasBox()
        .focused($focus, equals: "\u{1}more")
        .help(aliases.joined(separator: ", "))
    }
}

/// One alias, with a small x at its corner while the pointer or the keyboard is on it (UX 37).
private struct AliasChip: View {
    let alias: String
    let query: String
    let focus: FocusState<String?>.Binding
    let remove: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let reach: CGFloat = 6

    var body: some View {
        let shows = hovered || focus.wrappedValue == alias
        ProjectsTree.pieces(alias, finding: query).marked
            .font(ReaderTheme.Size.chip)
            .foregroundStyle(ReaderTheme.muted)
            .lineLimit(1)
            .fixedSize()
            .aliasBox()
            // Room for the x past the corner, so reaching for it does not leave the chip.
            .padding([.top, .trailing], Self.reach)
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .resizable()
                        .fontWeight(.bold)
                        .frame(width: 6, height: 6)
                        .foregroundStyle(ReaderTheme.canvas)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(ReaderTheme.text))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focused(focus, equals: alias)
                // Not quite gone, so the keyboard can still reach it.
                .opacity(shows ? 1 : 0.001)
                .animation(Theme.Motion.wash(entering: shows, reduceMotion: reduceMotion), value: shows)
                .accessibilityLabel(L10n.format("Remove the alias %@", alias))
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .padding([.top, .trailing], -Self.reach)
            .zIndex(shows ? 1 : 0)
    }
}

extension View {
    fileprivate func aliasBox() -> some View {
        padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).fill(ReaderTheme.rail))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.line))
    }
}

extension [MomentHit.Piece] {
    /// The runs as one text: what was typed in full ink, the rest in the colour around it.
    var marked: Text {
        reduce(Text(verbatim: "")) { text, piece in
            text + (piece.matches ? Text(verbatim: piece.text).foregroundColor(ReaderTheme.text) : Text(verbatim: piece.text))
        }
    }
}

// MARK: - Find

/// "Find a project", in the heading's line. It widens while it is in use; Esc empties it and
/// leaves it, before Esc leaves the page.
struct ProjectFindField: View {
    @Binding var query: String
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let wide = focused || !query.isEmpty
        let title = String(localized: "Find a project", comment: "Placeholder")
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(ReaderTheme.Size.small)
                .accessibilityHidden(true)
            TextField(title, text: $query, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .labelsHidden()
                .accessibilityLabel(title)
                .foregroundStyle(ReaderTheme.text)
                // AppKit dims a prompt whatever its colour, so the words are drawn here.
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text(title)
                            .fixedSize()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .font(ReaderTheme.Size.rowDetail)
                .frame(width: wide ? 150 : 83, alignment: .leading)
                .focused($focused)
                .onExitCommand(perform: clear)
                .pointerBackAfterTyping()
        }
        .foregroundStyle(ReaderTheme.muted)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: wide)
        // With the caret elsewhere, Esc still ends the search before it leaves the page.
        .settingsEscapeLayer(isOpen: !query.isEmpty, close: clear)
        .onChange(of: focused) { _, now in if !now { NSCursor.setHiddenUntilMouseMoves(false) } }
    }

    private func clear() {
        query = ""
        focused = false
    }
}
