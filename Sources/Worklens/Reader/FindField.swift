import SwiftUI
import WorklensCore

enum FindCopy {
    static var placeholder: String { String(localized: "Find a moment", comment: "Command-F field") }
}

/// UX 19: ⌘F over a reading page. The newest moments that hold every word you type, from what is
/// already on this Mac; one opens on its day with the detail window scrolled to it.
struct FindField: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    /// The words the list below answers, so "Nothing found" never shows for words still being read.
    @State private var answered = ""
    @State private var hits: [MomentHit] = []
    @State private var lit = 0
    /// Return came before the answer to what was typed: its first moment opens when it arrives.
    @State private var opensFirst = false
    /// Where the pointer was when the list was last drawn or pointed at.
    @State private var pointer = NSEvent.mouseLocation
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(ReaderTheme.Size.small)
                    .foregroundStyle(ReaderTheme.muted)
                    .accessibilityHidden(true)
                TextField(FindCopy.placeholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(ReaderTheme.Size.findQuery)
                    .focused($focused)
            }
            .padding(.horizontal, 16)
            .frame(height: Self.rowHeight)
            if !answered.isEmpty {
                Rectangle().fill(ReaderTheme.line).frame(height: 1)
                if hits.isEmpty {
                    Text(MomentSearch.nothing(answered))
                        .font(ReaderTheme.Size.control)
                        .foregroundStyle(ReaderTheme.muted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                } else {
                    results
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
                .fill(ReaderTheme.canvas)
                .shadow(color: ReaderTheme.tooltipShadow, radius: 20, y: 12)
        )
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
        .contentShape(Rectangle())
        .background(OverlayKeys(typesIntoField: true, key: press) { model.readerOverlay = nil })
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { model.readerOverlay = nil }
        // Next turn: the page behind lets go of the keyboard first, and the field is in the window.
        .onAppear { DispatchQueue.main.async { focused = true } }
        .pointerBackAfterTyping()
        .task(id: query) { await search() }
    }

    private var results: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                .fill(ReaderTheme.active)
                .opacity(0.7)
                .frame(height: Self.rowHeight)
                .offset(y: Self.rowHeight * CGFloat(lit))
                .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: lit)
            VStack(spacing: 0) {
                ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                    Button { model.openMoment(hit) } label: { FindRow(hit: hit).frame(height: Self.rowHeight) }
                        .buttonStyle(StillButtonStyle())
                        .modifier(PointingHandCursor())
                        // The pointer moves the light only when it moves itself, never because the
                        // list was drawn under it.
                        .onContinuousHover { phase in
                            guard case .active = phase, pointer != NSEvent.mouseLocation else { return }
                            pointer = NSEvent.mouseLocation
                            if lit != index { lit = index }
                        }
                        .accessibilityAddTraits(index == lit ? .isSelected : [])
                }
            }
        }
        .padding(6)
    }

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func search() async {
        let typed = typed
        opensFirst = false
        guard !typed.isEmpty else {
            (hits, answered, lit) = ([], "", 0)
            return
        }
        // A breath, so a fast typist asks once.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        let found = await model.findMoments(typed)
        guard !Task.isCancelled else { return }
        pointer = NSEvent.mouseLocation
        (hits, answered, lit) = (found, typed, 0)
        if opensFirst, let first = found.first { return model.openMoment(first) }
        if found.isEmpty { AccessibilityNotification.Announcement(MomentSearch.nothing(typed)).post() } else { readOut() }
    }

    private func press(_ key: OverlayKeys.Key) -> Bool {
        switch key {
        case .left, .right: return false
        case .up: move(by: -1)
        case .down: move(by: 1)
        case .open:
            if answered != typed { opensFirst = true } else if hits.indices.contains(lit) { model.openMoment(hits[lit]) }
        case .close: model.readerOverlay = nil
        }
        return true
    }

    private func move(by offset: Int) {
        guard hits.indices.contains(lit + offset) else { return }
        lit += offset
        readOut()
    }

    /// The keyboard stays in the field, so the row Return would open is read out.
    private func readOut() {
        AccessibilityNotification.Announcement("\(hits[lit].when()), \(hits[lit].appName). \(hits[lit].text)").post()
    }
}

/// When, in which app, and the words with what you typed in them.
private struct FindRow: View {
    let hit: MomentHit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(hit.when())
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.bar)
                    .fill(Color(hex: AppPalette.hex(forApp: hit.appName, key: hit.appKey)))
                    .frame(width: 8, height: 8)
                    .padding(.leading, 6)
                    .accessibilityHidden(true)
                Text(hit.appName)
            }
            .font(ReaderTheme.Size.small)
            .monospacedDigit()
            .foregroundStyle(ReaderTheme.muted)
            hit.line.reduce(Text(verbatim: "")) { line, piece in
                line + Text(verbatim: piece.text).fontWeight(piece.matches ? .semibold : .regular)
            }
            .font(ReaderTheme.Size.moment)
            .foregroundStyle(ReaderTheme.text)
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The moment, in the detail window

private struct FoundMomentKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private extension EnvironmentValues {
    /// The row of the detail window ⌘F opened it on, while it is washed.
    var foundMoment: String? {
        get { self[FoundMomentKey.self] }
        set { self[FoundMomentKey.self] = newValue }
    }
}

/// Around the detail window's list: scrolls to the moment ⌘F opened it on, and washes it once.
struct FoundMomentScroll<Content: View>: View {
    let request: WaterfallDetailRequest
    let detail: WaterfallDetail
    @ViewBuilder let content: () -> Content
    @State private var washed: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { list in
            content()
                .environment(\.foundMoment, washed)
                .task(id: request.found) {
                    washed = nil
                    guard let row = request.found?.row(in: detail) else { return }
                    // Once the list is laid out, and once the window is up to be looked at.
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled else { return }
                    list.scrollTo(row, anchor: .center)
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    // Again: the list measures its rows as it draws them, so the first can land short.
                    list.scrollTo(row, anchor: .center)
                    withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.12)) { washed = row }
                    try? await Task.sleep(for: .milliseconds(750))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.45)) { washed = nil }
                }
        }
    }
}

extension View {
    func foundMomentWash(_ id: String) -> some View { modifier(FoundMomentWash(id: id)) }
}

private struct FoundMomentWash: ViewModifier {
    let id: String
    @Environment(\.foundMoment) private var washed

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.row)
                .fill(ReaderTheme.active)
                .opacity(washed == id ? 1 : 0)
        )
    }
}

extension View {
    /// Typing hides the pointer until the mouse moves. When the field goes while it is still
    /// hidden, nothing under it answers to pointing, so the pointer comes back with the field's end.
    func pointerBackAfterTyping() -> some View {
        onDisappear { NSCursor.setHiddenUntilMouseMoves(false) }
    }
}
