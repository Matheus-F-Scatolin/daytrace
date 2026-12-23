import SwiftUI
import WorklensCore

enum ReaderMonthCopy {
    static var previous: String { String(localized: "Previous month", comment: "Calendar under the date") }
    static var next: String { String(localized: "Next month", comment: "Calendar under the date") }
    static var titleHint: String {
        String(localized: "Opens a month to pick from", comment: "VoiceOver hint on the page's date")
    }
}

/// UX 18: the month under the date on Today, or under the week on Weeks. Days with something
/// recorded open; the square stands on the day you are on and glides as the arrows move it.
struct ReaderCalendarCard: View {
    @ObservedObject var model: AppModel
    /// Where the page's title is, in this card's space: a click there closes the card itself.
    let title: CGRect
    @State private var month: ReaderMonth
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight: CGFloat = 30
    private static let column: CGFloat = (260 - 24) / 7

    init(model: AppModel, mode: ReaderMonth.Mode, title: CGRect) {
        self.model = model
        self.title = title
        let today = DayBoundaries.dayString(Date())
        let selected: String = switch model.readerSelection {
        case let .day(day)?: day
        case let .week(monday)?: monday
        case nil: today
        }
        // The days already read, until the whole history is in.
        _month = State(initialValue: ReaderMonth(
            mode: mode, selected: selected, recorded: model.readerWeeks.flatMap(\.days).map(\.day), today: today
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 6)
            HStack(spacing: 0) {
                ForEach(Array(ReaderMonth.weekdayLetters().enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(ReaderTheme.Size.axis)
                        .foregroundStyle(ReaderTheme.muted)
                        .frame(width: Self.column, height: 18)
                }
            }
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                grid
                    .id(month.month)
                    .transition(.opacity)
            }
            .frame(height: Self.rowHeight * CGFloat(ReaderMonth.rows), alignment: .top)
            .animation(Theme.Motion.crossfade, value: month.month)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
                .fill(ReaderTheme.canvas)
                .shadow(color: ReaderTheme.tooltipShadow, radius: 17, y: 10)
                .shadow(color: .black.opacity(0.05), radius: 3, y: 2)
        )
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
        .contentShape(Rectangle())
        .background(OverlayKeys(keeping: title, key: press) { model.readerOverlay = nil })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(month.title())
        .accessibilityAction(.escape) { model.readerOverlay = nil }
        .task {
            if let days = await model.allRecordedDays(), !days.isEmpty { month.setRecorded(days) }
        }
        // The day under the pointer went with its month.
        .onChange(of: month.month) { _, _ in hovered = nil }
    }

    private var header: some View {
        HStack(spacing: 0) {
            ReaderChevron(
                systemName: "chevron.left", label: ReaderMonthCopy.previous,
                enabled: month.canTurn(by: -1), font: ReaderTheme.Size.monthChevron
            ) { month.turn(by: -1) }
            Text(month.title())
                .font(ReaderTheme.Size.monthTitle)
                .foregroundStyle(ReaderTheme.text)
                .frame(maxWidth: .infinity)
                .contentTransition(.opacity)
                .animation(Theme.Motion.crossfade, value: month.month)
                .accessibilityAddTraits(.isHeader)
            ReaderChevron(
                systemName: "chevron.right", label: ReaderMonthCopy.next,
                enabled: month.canTurn(by: 1), font: ReaderTheme.Size.monthChevron
            ) { month.turn(by: 1) }
        }
        .frame(height: 28)
    }

    // MARK: The days

    private var grid: some View {
        let cells = month.cells
        let weeks = month.mode == .week
        return ZStack(alignment: .topLeading) {
            if let hovered, let cell = cells.first(where: { $0.day == hovered }) {
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(ReaderTheme.rail)
                    .modifier(CellFrame(cell: cell, whole: weeks, column: Self.column, row: Self.rowHeight))
                    .transition(.opacity)
            }
            // Drawn in place when the month turns; it glides only inside a month.
            if let cell = cells.first(where: { $0.day == month.cursor && $0.number != nil }) {
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(ReaderTheme.active)
                    .modifier(CellFrame(cell: cell, whole: weeks, column: Self.column, row: Self.rowHeight))
                    .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: month.cursor)
            }
            ForEach(cells) { cell in
                if cell.number != nil { number(cell) }
            }
            if weeks {
                ForEach(cells.filter { $0.column == 0 }) { cell in weekButton(cell) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Theme.Motion.wash(entering: hovered != nil, reduceMotion: reduceMotion), value: hovered)
    }

    @ViewBuilder
    private func number(_ cell: ReaderMonth.Cell) -> some View {
        let label = Text(verbatim: "\(cell.number ?? 0)")
            .font(ReaderTheme.Size.control)
            .fontWeight(cell.isToday ? .semibold : .regular)
            .monospacedDigit()
            .foregroundStyle(cell.isToday ? ReaderTheme.accentInk : cell.opens ? ReaderTheme.text : ReaderTheme.faint)
            .opacity(cell.opens || cell.isToday ? 1 : 0.75)
            .frame(width: Self.column, height: Self.rowHeight)
            .contentShape(Rectangle())
        let place = CGSize(width: Self.column * CGFloat(cell.column), height: Self.rowHeight * CGFloat(cell.row))
        if month.mode == .week {
            label.offset(place).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            Button { pick(cell.day) } label: { label }
                .buttonStyle(StillButtonStyle())
                .disabled(!cell.opens)
                .modifier(HoverCell(day: cell.day, opens: cell.opens, hovered: $hovered))
                .accessibilityLabel(month.spoken(cell.day))
                .accessibilityAddTraits(cell.day == month.cursor ? .isSelected : [])
                .offset(place)
        }
    }

    private func weekButton(_ cell: ReaderMonth.Cell) -> some View {
        Button { pick(cell.day) } label: {
            Color.clear
                .frame(width: Self.column * 7, height: Self.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(StillButtonStyle())
        .disabled(!cell.opens)
        .modifier(HoverCell(day: cell.day, opens: cell.opens, hovered: $hovered))
        .accessibilityLabel(month.spoken(cell.day))
        .accessibilityAddTraits(cell.day == month.cursor ? .isSelected : [])
        .offset(y: Self.rowHeight * CGFloat(cell.row))
    }

    // MARK: Picking

    private func pick(_ day: String) {
        guard let picked = month.pick(day) else { return }
        let page: ReaderSelection = month.mode == .week ? .week(picked) : .day(picked)
        model.readerOverlay = nil
        // The page you are on already: the month just closes.
        guard model.readerSelection != page else { return }
        Task { await model.go(to: page) }
    }

    private func press(_ key: OverlayKeys.Key) -> Bool {
        switch key {
        case .left: move(.left)
        case .right: move(.right)
        case .up: move(.up)
        case .down: move(.down)
        case .open: pick(month.cursor)
        case .close: model.readerOverlay = nil
        }
        return true
    }

    private func move(_ arrow: ReaderMonth.Arrow) {
        guard month.move(arrow) else { return }
        // The square is not a focus VoiceOver follows, so the day it lands on is read out.
        AccessibilityNotification.Announcement(month.spoken(month.cursor)).post()
    }
}

/// A day's place in the grid, or its whole week's.
private struct CellFrame: ViewModifier {
    let cell: ReaderMonth.Cell
    let whole: Bool
    let column: CGFloat
    let row: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(width: (whole ? column * 7 : column) - 6, height: row - 2)
            .offset(x: (whole ? 0 : column * CGFloat(cell.column)) + 3, y: row * CGFloat(cell.row) + 1)
    }
}

private struct HoverCell: ViewModifier {
    let day: String
    let opens: Bool
    @Binding var hovered: String?

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside, opens { hovered = day } else if hovered == day { hovered = nil }
            }
            .pointingHand(hovered == day)
    }
}
