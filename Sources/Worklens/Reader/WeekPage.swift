import AppKit
import SwiftUI
import WorklensCore

/// The Weeks page: the week's calendar (reader redesign).
///
/// Which stretch is which colour is `WeekCalendar`'s decision; this only lays the blocks out.
struct WeekPage: View {
    @ObservedObject var model: AppModel
    let document: ReaderDocument
    /// D2: ‹ › or ← → pressed on the newest or oldest week nudges the title. The reader window
    /// owns it, because its keyboard shortcuts bump it too.
    var nudge: Binding<ReaderNudge> = .constant(ReaderNudge())
    /// E6: the legend entry the pointer rests on, and the one a click keeps lit.
    @State private var legendFocused: WeekCalendar.LegendKey?
    @State private var legendKept: WeekCalendar.LegendKey?
    /// Where the grid opens scrolled to: where it was, after Back to week; else the top. Read once,
    /// when the page arrives.
    @State private var scrollRestore: UnitPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, document: ReaderDocument, nudge: Binding<ReaderNudge> = .constant(ReaderNudge())) {
        self.model = model
        self.document = document
        self.nudge = nudge
        _scrollRestore = State(initialValue: model.readerWeekScrollRestore)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 14)
                .padding(.bottom, 18)
            if let calendar = document.calendar, !calendar.isEmpty {
                // The hours take the room the window has; the legend and the day headers stay up
                // while they scroll.
                GeometryReader { page in
                    VStack(alignment: .leading, spacing: 0) {
                        WeekLegend(week: calendar, focused: $legendFocused, kept: $legendKept)
                            .padding(.horizontal, WeekGrid.inset)
                        WeekGrid(
                            model: model, week: calendar, legendFocus: legendFocused ?? legendKept,
                            gridHeight: CGFloat(ReaderLayout.gridHeight(page: Double(page.size.height))),
                            scrollRestore: scrollRestore,
                            // Remembered for Back to week, which returns to this week scrolled as it was.
                            // Only a scroll reports itself, so where it opens and a week turned under
                            // the same scroll (below) are written down too.
                            scrolled: { model.readerWeekScroll = (weekKey, $0) }
                        )
                        .background { Color.clear.padding(.horizontal, WeekGrid.inset).tourAnchor(.week) }
                    }
                }
                .onAppear { model.readerWeekScroll = (weekKey, scrollRestore ?? .topLeading) }
                .readerTurningDim(model.readerIsTurning)
            } else {
                EmptyPageLines(
                    title: ReaderShellCopy.nothing(document.selection),
                    detail: model.readerEmptyDetail(for: document.selection)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A kept entry stays while the next week has it too, so one app can be followed from week
        // to week.
        .onChange(of: weekKey) { _, _ in
            legendKept = document.calendar?.keeping(legendKept)
            // One only pointed at ends with its week: its entry may have moved from under the
            // pointer, and would never hear it leave.
            legendFocused = nil
            model.readerWeekScroll?.monday = weekKey
        }
        // Esc lets go of the kept entry, as a second click does.
        .background(ReaderEscape(isActive: legendKept != nil && model.settingsSection == nil) {
            // During the tour Esc is the tour's.
            guard legendKept != nil, model.tour.state == nil else { return false }
            legendKept = nil
            return true
        })
    }

    private var weekKey: String {
        if case let .week(monday) = document.selection { return monday }
        return document.calendar?.monday ?? ""
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    // Side by side before the title, so neither moves as its length changes.
                    HStack(spacing: 2) {
                        ReaderChevron(
                            systemName: "chevron.left", label: ReaderShellCopy.previousWeek, key: "\u{2190}",
                            enabled: model.canStepReader(by: 1), atEnd: { nudge.wrappedValue.bump(step: 1) }
                        ) { model.stepWeek(by: 1) }
                        ReaderChevron(
                            systemName: "chevron.right", label: ReaderShellCopy.nextWeek, key: "\u{2192}",
                            enabled: model.canStepReader(by: -1), atEnd: { nudge.wrappedValue.bump(step: -1) }
                        ) { model.stepWeek(by: -1) }
                    }
                    // E1: pushes the way you travelled, with the grid under it.
                    ReaderTurningTitle(
                        key: weekKey,
                        text: document.calendar?.title ?? document.title,
                        size: 30, kerning: -0.45
                    )
                        .readerTurningDim(model.readerIsTurning)
                        .readerNudge(nudge.wrappedValue)
                        .accessibilityAddTraits(.isHeader)
                        .readerCalendarTitle(model)
                    // I7: the sample says so beside its title too.
                    if model.isShowingSampleWeek { SamplePill() }
                }
                if let line = document.calendar?.line {
                    Text(line)
                        .font(ReaderTheme.Size.control)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.muted)
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: line)
                }
            }
            Spacer(minLength: 12)
        }
        // Over the header's far end rather than in it, so the title never moves as it comes and
        // goes.
        .overlay(alignment: .bottomTrailing) {
            if offersBackToThisWeek {
                ReturnCapsule(title: ReaderShellCopy.backToThisWeek, key: "T") { model.showTodayFromKeyboard() }
                    .transition(Theme.Motion.transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.6).combined(with: .opacity),
                            removal: .scale(scale: 0.8).combined(with: .opacity)
                        ),
                        reduceMotion: reduceMotion
                    ))
            }
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: offersBackToThisWeek)
    }

    private var offersBackToThisWeek: Bool { model.readerOffersBackToThisWeek(from: weekKey) }
}

/// The week's named apps, Others when a block is drawn as Others, and the meeting swatch, above
/// the grid.
///
/// E6: each entry is a control. Resting on one dims every block and chip that is not it, so one
/// app's week stands out; a click keeps it lit until a second click, Esc, or a week without it.
/// The entry itself lights at once; only the grid waits, so a pointer on its way past does not
/// flash it.
struct WeekLegend: View {
    let week: WeekCalendar.Week
    /// The entry the grid dims for.
    @Binding var focused: WeekCalendar.LegendKey?
    @Binding var kept: WeekCalendar.LegendKey?
    /// The entry under the pointer.
    @State private var hovered: WeekCalendar.LegendKey?
    @State private var rest: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Entries both weeks share glide to their new places and the others fade. Under Reduce
        // Motion nothing travels: the whole row crossfades to the next week's.
        ZStack(alignment: .topLeading) {
            HStack(spacing: 6) {
                ForEach(week.legend, id: \.self) { key in
                    item(key)
                        .transition(.opacity.animation(.easeOut(duration: MotionToken.reducedDuration)))
                }
            }
            .id(reduceMotion ? week.monday : "")
            .transition(.opacity)
        }
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: week.monday)
        .font(ReaderTheme.Size.rowDetail)
        .padding(.leading, -6)
        .padding(.bottom, 18)
        .onChange(of: week.monday) { _, _ in
            // Nothing waiting may light the grid for an entry of the week before.
            rest?.cancel()
            hovered = nil
        }
        .onDisappear { rest?.cancel() }
    }

    private func item(_ key: WeekCalendar.LegendKey) -> some View {
        WeekLegendEntry(
            name: name(key), swatch: swatch(key), isLit: (hovered ?? kept) == key, isKept: kept == key
        ) {
            kept = kept == key ? nil : key
        }
        .onHover { inside in
            if inside {
                hovered = key
                focus(key)
            } else if hovered == key {
                hovered = nil
                focus(nil)
            }
        }
    }

    private func focus(_ key: WeekCalendar.LegendKey?) {
        rest?.cancel()
        let wait = WeekHover.legendWait(arriving: key != nil, isFocused: focused != nil)
        guard wait > 0 else {
            focused = key
            return
        }
        rest = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            focused = key
        }
    }

    private func name(_ key: WeekCalendar.LegendKey) -> String {
        switch key {
        case let .category(category): return category.name
        case .meeting: return ReaderShellCopy.meeting
        }
    }

    @ViewBuilder
    private func swatch(_ key: WeekCalendar.LegendKey) -> some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.swatch)
        switch key {
        case .category(.others): shape.fill(ReaderTheme.others)
        case let .category(category): shape.fill(Color(hex: week.colorHex(category)))
        case .meeting: shape.fill(ReaderTheme.surface).overlay(shape.strokeBorder(ReaderTheme.faint))
        }
    }
}

/// One legend entry: its swatch and name, lit while it has the focus.
private struct WeekLegendEntry<Swatch: View>: View {
    let name: String
    let swatch: Swatch
    let isLit: Bool
    let isKept: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                swatch.frame(width: 10, height: 10)
                Text(name)
            }
            .foregroundStyle(isLit ? ReaderTheme.text : ReaderTheme.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).fill(ReaderTheme.active)
                    .opacity(isLit ? 1 : 0)
            )
            .contentShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip))
        }
        .buttonStyle(ReaderPressStyle())
        .modifier(PointingHandCursor())
        .animation(Theme.Motion.wash(entering: isLit, reduceMotion: reduceMotion), value: isLit)
        .accessibilityAddTraits(isKept ? .isSelected : [])
    }
}

/// Seven columns, 08:00 to 20:00 at forty points an hour or as tall as the window allows. A week
/// that runs earlier or later squeezes its wider window into the same height. The day headers stay
/// up while the hours scroll, with a hairline under them once they have.
struct WeekGrid: View {
    @ObservedObject var model: AppModel
    let week: WeekCalendar.Week
    /// E6: the legend entry being looked at; everything else steps back.
    var legendFocus: WeekCalendar.LegendKey? = nil
    /// The hours' height, from `ReaderLayout.gridHeight`.
    let gridHeight: CGFloat
    /// Where the hours open scrolled to, and where they are scrolled to from then on.
    let scrollRestore: UnitPoint?
    let scrolled: (UnitPoint) -> Void
    /// The page's margin, kept inside so the scroller runs at the window's edge.
    static let inset: CGFloat = 28

    /// The hours have moved under the day headers.
    @State private var isScrolled = false
    /// The block or chip under the pointer, as `day|b|id` or `day|m|id`.
    @State private var hot: String?
    /// I3: a frame of the README's hero loop, set only by `render-demo`.
    @Environment(\.demoFrame) private var demo
    /// E6: where the tooltip is drawn. It outlives `hot` so the card fades out where it was, and
    /// it is one view throughout, so it glides from block to block rather than popping.
    @State private var shownTip: String?
    @State private var tipVisible = false
    /// The card's wait before it follows the pointer.
    @State private var tipTask: Task<Void, Never>?
    /// E6: the day whose header is under the pointer; its column takes a faint wash.
    @State private var hoveredDay: String?
    /// The day Back to week came from, its column washed for a moment.
    @State private var returnedDay: String?
    @State private var returnWash = false
    /// I2: on the tour's "Your week" stop a block's tooltip is held open, so the stop shows a
    /// sentence without anybody having to find a block.
    @ObservedObject private var tour = AppModel.shared.tour
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let hoursWidth: CGFloat = 50
    private let headerHeight: CGFloat = 44
    private var perMinute: CGFloat { gridHeight / CGFloat(week.windowEnd - week.windowStart) }
    /// The even hours inside the window, where the labels and the faint lines sit.
    private var evenHours: [Int] {
        let first = Int(week.windowStart / 60) + 1
        let last = Int(week.windowEnd / 60) - 1
        return first <= last ? (first...last).filter { $0.isMultiple(of: 2) } : []
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let column = self.column(in: geometry.size.width)
                turning {
                    ForEach(Array(week.days.enumerated()), id: \.element.id) { index, day in
                        dayHeader(day, width: column)
                            .frame(width: column, height: headerHeight, alignment: .topLeading)
                            .offset(x: hoursWidth + CGFloat(index) * column)
                    }
                }
            }
            .frame(height: headerHeight)
            .padding(.horizontal, Self.inset)
            .overlay(alignment: .bottom) {
                Rectangle().fill(ReaderTheme.line).frame(height: 1)
                    .opacity(isScrolled ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: isScrolled)
                    .accessibilityHidden(true)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    grid
                        .padding(.horizontal, Self.inset)
                        .padding(.bottom, 36)
                        .background {
                            GeometryReader { content in
                                Color.clear.onChange(
                                    of: content.frame(in: .named(Self.scrollSpace)).minY < -0.5, initial: true
                                ) { _, moved in isScrolled = moved }
                            }
                        }
                        .id(Self.top)
                }
                .coordinateSpace(name: Self.scrollSpace)
                // Weeks pressed while it is already up: this week, from the top.
                .onChange(of: model.readerWeekToTop) { _, _ in
                    withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                        scroll.scrollTo(Self.top, anchor: .top)
                    }
                }
                .defaultScrollAnchor(scrollRestore)
                .modifier(WeekScrollMemory(record: scrolled))
            }
        }
        .frame(minWidth: hoursWidth + 7 * 84)
        // `initial`: a grid that arrives with a block already open (the tour's "Your week" stop)
        // shows its card too; only a change used to.
        .onChange(of: opened, initial: true) { _, new in aim(at: new) }
        .onDisappear { tipTask?.cancel() }
        .task(id: week.monday) { await washReturnedDay() }
        .onChange(of: week.monday) { _, _ in
            tipTask?.cancel()
            hot = nil
            shownTip = nil
            tipVisible = false
            hoveredDay = nil
        }
    }

    private static let scrollSpace = "week-hours"
    private static let top = "week-top"

    private func column(in width: CGFloat) -> CGFloat {
        (width - hoursWidth) / CGFloat(max(1, week.days.count))
    }

    /// E1: the week's days are one piece that turns with the week, headers and columns together.
    /// It comes in 8 pt from the side you travelled from while the last week fades; the hour axis
    /// beside it stays put.
    private func turning(@ViewBuilder _ days: () -> some View) -> some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading, content: days)
                .id(week.monday)
                .transition(.asymmetric(
                    insertion: Theme.Motion.transition(
                        .opacity.combined(with: .offset(x: -model.readerTurn.sign * ReaderMotion.weekSlide)),
                        reduceMotion: reduceMotion
                    ),
                    removal: .opacity
                ))
        }
        .animation(
            reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderMotion.weekDuration),
            value: week.monday
        )
    }

    private var grid: some View {
        GeometryReader { geometry in
            let column = self.column(in: geometry.size.width)
            ZStack(alignment: .topLeading) {
                hours
                turning {
                    ForEach(Array(week.days.enumerated()), id: \.element.id) { index, day in
                        dayColumn(day, width: column)
                            .frame(width: column, height: gridHeight, alignment: .topLeading)
                            .offset(x: hoursWidth + CGFloat(index) * column)
                    }
                }
            }
            // The card keeps itself inside what the scroll view shows. It reads that through a
            // reader of its own, so scrolling places the card again and not the whole grid.
            .overlay {
                GeometryReader { proxy in
                    tooltip(
                        column: column,
                        visible: proxy.bounds(of: .scrollView)
                            ?? CGRect(x: 0, y: 0, width: geometry.size.width, height: geometry.size.height)
                    )
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: gridHeight + 8)
    }

    /// Back to week says where you were: that day's column washes in, holds, and fades. A fade
    /// only, so it is the same under Reduce Motion.
    private func washReturnedDay() async {
        returnWash = false
        guard let day = model.readerWeekReturnDay, week.days.contains(where: { $0.day == day }) else { return }
        model.readerWeekReturnDay = nil
        returnedDay = day
        withAnimation(.easeOut(duration: WeekHover.returnWashIn)) { returnWash = true }
        try? await Task.sleep(for: .seconds(WeekHover.returnWashIn + WeekHover.returnWashHold))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: WeekHover.returnWashOut)) { returnWash = false }
    }

    private var tourOpens: Bool { tour.state?.stop == .week }

    /// The tooltip that is open: the tour's block while it is on its stop, else the hovered one.
    private var opened: String? {
        if let demo { return demo.pinnedBlock.map { "\($0.day)|b|\($0.block)" } }
        if tourOpens, let held = week.tourBlock { return "\(held.day)|b|\(held.block.id)" }
        return hot
    }

    /// Sends the card after the pointer. The block under it lifts at once; the first card waits a
    /// moment, so crossing the grid does not flash one, and an open card outlives the gap between
    /// two blocks. A card the tour or a demo frame holds open does not wait.
    private func aim(at new: String?) {
        tipTask?.cancel()
        let held = demo != nil || (new != nil && tourOpens)
        let wait = held ? 0 : WeekHover.cardWait(arriving: new != nil, isUp: tipVisible)
        guard wait > 0 else { return present(new) }
        tipTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            present(new)
        }
    }

    /// Like Today's: the card fades in where it lands, glides between blocks, fades out in place.
    private func present(_ new: String?) {
        guard let new else {
            withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: WeekHover.cardFadeOut)) {
                tipVisible = false
            }
            return
        }
        if !tipVisible {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { shownTip = new }
            withAnimation(Theme.Motion.crossfade) { tipVisible = true }
        } else {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select)) { shownTip = new }
        }
    }

    /// The grid stepping back for a legend entry, and a little slower coming back.
    private var dimming: Animation {
        reduceMotion
            ? Theme.Motion.crossfade
            : .easeOut(duration: legendFocus == nil ? WeekHover.dimOut : WeekHover.dimIn)
    }

    private func y(_ minute: Double) -> CGFloat { CGFloat(minute - week.windowStart) * perMinute }

    /// The block or chip that is lifted: the hovered one, or the hero frame's pinned block while
    /// `render-demo` draws one (I3). A rendered frame never runs `present`, so its tooltip reads
    /// this too.
    private var shown: String? {
        guard demo != nil else { return hot }
        return opened
    }

    /// How far a block or chip has filled in, while a hero frame is drawn: column by column, and
    /// the blocks of a column, then its chips, one after another. Nil in the app.
    private func fill(_ day: WeekCalendar.Day, _ id: String) -> Double? {
        guard let demo, let column = week.days.firstIndex(where: { $0.day == day.day }) else { return nil }
        let order = day.blocks.firstIndex { $0.id == id }
            ?? day.meetings.firstIndex { $0.id == id }.map { day.blocks.count + $0 } ?? 0
        return HeroLoop.blockFill(column: column, block: order, elapsed: demo.elapsed)
    }

    /// One line of a chip's title, padding included, and a block's label: the heights
    /// `WeekCalendar.placement` keeps clear of each other (#357). A block's label is one line with
    /// thin padding, so a half hour (twenty points, seventeen once the gap under it is taken off)
    /// still carries its app's name (#357 second pass).
    private let chipLabelHeight: CGFloat = 20
    private let blockLabelHeight: CGFloat = 17
    /// The gap under every block, so two blocks one after the other read as two.
    private let blockGap: CGFloat = 3

    private func placement(_ day: WeekCalendar.Day) -> WeekCalendar.Placement {
        WeekCalendar.placement(
            day,
            chipMinutes: Double(chipLabelHeight / perMinute),
            labelMinutes: Double((blockLabelHeight + blockGap) / perMinute),
            windowStart: week.windowStart,
            windowEnd: week.windowEnd
        )
    }

    private var hours: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(evenHours, id: \.self) { hour in
                Text(String(format: "%02d:00", hour))
                    .font(ReaderTheme.Size.axis)
                    .monospacedDigit()
                    .foregroundStyle(ReaderTheme.faint)
                    .frame(width: hoursWidth - 10, alignment: .trailing)
                    .offset(y: y(Double(hour) * 60) - 7)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dayHeader(_ day: WeekCalendar.Day, width: CGFloat) -> some View {
        let label = VStack(alignment: .leading, spacing: 1) {
            Text(day.label)
                .font(ReaderTheme.Size.control.weight(.semibold))
                .foregroundStyle(day.isToday ? ReaderTheme.accent : ReaderTheme.text)
            Text(day.subtitle)
                .font(ReaderTheme.Size.rowDetail)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.muted)
        }
        .padding(.horizontal, 6)
        if day.hasData {
            // E6: the header says it opens its day: a rail-toned tint, a chevron sliding in
            // beside the date, the pointing hand, and its column washed under it.
            let hovered = hoveredDay == day.day
            Button { model.openDayFromWeek(day.day) } label: {
                label
                    .padding(.vertical, 3)
                    .frame(width: max(0, width - 6), alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment).fill(ReaderTheme.rail)
                            .opacity(hovered ? 1 : 0)
                    )
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "chevron.right")
                            .font(ReaderTheme.Size.axis.weight(.semibold))
                            .foregroundStyle(ReaderTheme.muted)
                            .padding(.top, 6)
                            .padding(.trailing, 7)
                            .opacity(hovered ? 1 : 0)
                            .offset(x: hovered || reduceMotion ? 0 : -4)
                            .accessibilityHidden(true)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment))
            }
            .buttonStyle(ReaderPressStyle())
            .modifier(PointingHandCursor())
            .onHover { inside in
                if inside { hoveredDay = day.day } else if hoveredDay == day.day { hoveredDay = nil }
            }
            .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
            .help(ReaderShellCopy.openDay(day.label))
            .accessibilityLabel(ReaderShellCopy.openDay(day.label))
        } else {
            label
                .padding(.vertical, 3)
        }
    }

    private func dayColumn(_ day: WeekCalendar.Day, width: CGFloat) -> some View {
        let placed = placement(day)
        return ZStack(alignment: .topLeading) {
            // E6: the column a hovered header would open.
            Rectangle().fill(ReaderTheme.text.opacity(0.04))
                .frame(width: width, height: gridHeight)
                .opacity(hoveredDay == day.day ? 1 : 0)
                .animation(Theme.Motion.wash(entering: hoveredDay == day.day, reduceMotion: reduceMotion), value: hoveredDay)
                .accessibilityHidden(true)
            if returnedDay == day.day {
                Rectangle().fill(ReaderTheme.text.opacity(0.04))
                    .frame(width: width, height: gridHeight)
                    .opacity(returnWash ? 1 : 0)
                    .accessibilityHidden(true)
            }
            // Faint lines every two hours, and the column's left edge.
            Rectangle().fill(ReaderTheme.line.opacity(0.7)).frame(width: width, height: 1)
            ForEach(evenHours, id: \.self) { hour in
                Rectangle().fill(ReaderTheme.line.opacity(0.7))
                    .frame(width: width, height: 1)
                    .offset(y: y(Double(hour) * 60))
            }
            Rectangle().fill(ReaderTheme.line).frame(width: 1, height: gridHeight)
            ForEach(day.blocks) { block in
                if let drawn = placed.blocks[block.id] {
                    blockView(block, drawn: drawn, day: day, width: width, labelTop: placed.labels[block.id])
                } else if placed.hidden.contains(block.id) {
                    // Under a meeting's chip and not drawn, but still there for VoiceOver.
                    Color.clear
                        .frame(width: width - 8, height: max(1, CGFloat(block.end - block.start) * perMinute))
                        .offset(x: 4, y: y(block.start))
                        .accessibilityElement()
                        .accessibilityLabel(
                            "\(block.category.name), \(WeekCalendar.range(block.start, block.end))"
                        )
                }
            }
            // Each at least one line tall, so a short meeting's title is never clipped; a block
            // a chip stretches over is drawn from the chip's bottom, so the two never overlap.
            ForEach(day.meetings) { meeting in
                meetingView(meeting, day: day, width: width, drawn: placed.meetings[meeting.id])
            }
            if let now = day.nowMinute, now > week.windowStart, now < week.windowEnd {
                ZStack(alignment: .leading) {
                    Rectangle().fill(ReaderTheme.accent).frame(width: width, height: 2)
                    Circle().fill(ReaderTheme.accent).frame(width: 10, height: 10).offset(x: -5)
                }
                .offset(y: y(now) - 1)
                // Each minute it slides on rather than stepping; under Reduce Motion it steps.
                .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.number), value: now)
                // Over the blocks and chips, a lifted one too, and never in the pointer's way.
                .zIndex(4)
                .allowsHitTesting(false)
                .accessibilityLabel(String(localized: "Now", comment: "VoiceOver"))
            }
        }
    }

    private func blockView(
        _ block: WeekCalendar.Block, drawn: WeekCalendar.Placement.Span, day: WeekCalendar.Day,
        width: CGFloat, labelTop: Double?
    ) -> some View {
        let height = max(1, CGFloat(drawn.end - drawn.start) * perMinute - blockGap)
        let id = "\(day.day)|b|\(block.id)"
        // Below any meeting chip inside the block; nil is no room clear of every chip.
        let inset = labelTop.map { CGFloat($0 - drawn.start) * perMinute } ?? 0
        let room = labelTop == nil ? 0 : height - inset
        return VStack(alignment: .leading, spacing: 0) {
            if room >= blockLabelHeight {
                Text(block.category.name).fontWeight(.semibold).lineLimit(1)
            }
            if room >= 44 {
                // The times of the piece that is drawn, so the label agrees with the hours beside
                // it when a meeting's chip covers part of the block. The card says the same times, and
                // names what is left out (`WeekCalendar.cardTimes`).
                Text(WeekCalendar.range(drawn.start, drawn.end)).opacity(0.7).lineLimit(1)
                    // The narrowest window is a point or two short of both times.
                    .minimumScaleFactor(0.85)
            }
        }
        .font(ReaderTheme.Size.chip)
        .monospacedDigit()
        .foregroundStyle(ReaderTheme.ink)
        .padding(.horizontal, 8)
        .padding(.top, (room >= 22 ? 5 : 1.5) + inset)
        .padding(.bottom, room >= 22 ? 5 : 0)
        .frame(width: width - 8, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.block).fill(Color(hex: week.colorHex(block.category))))
        .clipped()
        .darkEdge(cornerRadius: ReaderTheme.Radius.block, isShown: shown == id)
        // E6: the block lifts under the pointer. The shadow goes on after the clip, or the clip
        // would cut it off.
        .lifted(shown == id, by: 1.5, shadow: 0.2, radius: 6, y: 5, reduceMotion: reduceMotion)
        .opacity(legendFocus?.dims(block) == true ? 0.16 : 1)
        .animation(dimming, value: legendFocus)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hot = id } else if hot == id { hot = nil }
        }
        .onTapGesture { openDay(day, WaterfallFocus(day: day.day, block: block, timeZone: .current)) }
        .modifier(PointingHandCursor())
        .modifier(DemoFill(progress: fill(day, block.id)))
        .offset(x: 4, y: y(drawn.start) + 1)
        .zIndex(hot == id ? 2 : 0)
        .accessibilityElement()
        .accessibilityLabel("\(block.category.name), \(WeekCalendar.range(block.start, block.end))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openDay(day, WaterfallFocus(day: day.day, block: block, timeZone: .current)) }
    }

    /// E6: a block or a chip opens its day with its bar pinned (the day page arrives with the
    /// reader's own page turn).
    private func openDay(_ day: WeekCalendar.Day, _ focus: WaterfallFocus?) {
        guard day.hasData else { return }
        hot = nil
        model.openDayFromWeek(day.day, opening: focus)
    }

    private func meetingView(
        _ meeting: WeekCalendar.Meeting, day: WeekCalendar.Day, width: CGFloat,
        drawn: WeekCalendar.Placement.Span?
    ) -> some View {
        let top = drawn?.start ?? max(week.windowStart, meeting.start)
        let bottom = drawn?.end ?? min(week.windowEnd, meeting.end)
        let height = max(1, CGFloat(bottom - top) * perMinute - 3)
        let id = "\(day.day)|m|\(meeting.id)"
        return VStack(alignment: .leading, spacing: 0) {
            // Never half a line: a chip too short for its title is blank, and its card names it.
            if WeekCalendar.showsTitle(chipHeight: height) {
                Text(meeting.title).fontWeight(.semibold).lineLimit(1)
            }
            if height >= 44 {
                Text(WeekCalendar.range(meeting.start, meeting.end))
                    .foregroundStyle(ReaderTheme.muted).lineLimit(1)
            }
        }
        .font(ReaderTheme.Size.chip)
        .monospacedDigit()
        .foregroundStyle(ReaderTheme.text)
        .padding(.horizontal, 8)
        .padding(.vertical, height >= 22 ? 5 : 1)
        .frame(width: width - 8, height: height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.block)
                .fill(ReaderTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.block).strokeBorder(ReaderTheme.line))
        )
        .clipped()
        .lifted(shown == id, by: 1, shadow: 0.14, radius: 4, y: 3, reduceMotion: reduceMotion)
        .opacity(legendFocus?.dimsMeetings == true ? 0.16 : 1)
        .animation(dimming, value: legendFocus)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hot = id } else if hot == id { hot = nil }
        }
        .onTapGesture { openDay(day, WaterfallFocus(day: day.day, meeting: meeting, timeZone: .current)) }
        .modifier(PointingHandCursor())
        .modifier(DemoFill(progress: fill(day, meeting.id)))
        .offset(x: 4, y: y(top) + 1)
        .opacity(bottom > top ? 1 : 0)
        .zIndex(hot == id ? 3 : 1)
        .accessibilityElement()
        .accessibilityLabel("\(meeting.title), \(WeekCalendar.range(meeting.start, meeting.end))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openDay(day, WaterfallFocus(day: day.day, meeting: meeting, timeZone: .current)) }
    }

    /// The hovered block's apps, or the hovered meeting's time, beside it: one card that glides
    /// from block to block and morphs into each one's content, as Today's does.
    @ViewBuilder
    private func tooltip(column: CGFloat, visible: CGRect) -> some View {
        if let tip = demo == nil ? shownTip : shown, let found = lookup(tip) {
            let start = hoursWidth + CGFloat(found.index) * column
            WeekCardPlacement(
                blockTop: found.top, columnStart: start, columnEnd: start + column, visible: visible
            ) {
                ReaderMorphingTooltip(id: tip, pinned: false) { card(found) }
                    .opacity(tipVisible || demo != nil ? 1 : 0)
            }
        }
    }

    @ViewBuilder
    private func card(_ found: Found) -> some View {
        // I2: the sentence that says what the stretch was, above its apps.
        if let block = found.block {
            let apps = WeekCalendar.cardApps(block.apps)
            let times = WeekCalendar.cardTimes(
                block, drawn: found.drawn, meetings: week.days[found.index].meetings
            )
            ReaderTooltip(
                title: block.category.name,
                value: times.shown,
                detail: block.summary,
                rows: apps.named.map { ($0.name, Waterfall.duration($0.minutes)) },
                rest: apps.rest.map { (ReaderShellCopy.more($0.count), Waterfall.duration($0.minutes)) },
                sentences: times.also.map { [$0] } ?? [],
                showsWholeDetail: tourOpens,
                chrome: false
            )
        } else if let meeting = found.meeting {
            ReaderTooltip(
                title: meeting.title,
                value: Waterfall.duration(meeting.minutes),
                detail: meeting.summary,
                sentences: [
                    "\(ReaderShellCopy.meeting) · \(WeekCalendar.range(meeting.start, meeting.end))",
                ],
                chrome: false
            )
        }
    }

    private typealias Found = (
        index: Int, top: CGFloat, block: WeekCalendar.Block?, drawn: WeekCalendar.Placement.Span?,
        meeting: WeekCalendar.Meeting?
    )

    /// The block or chip `id` names, and where it is drawn from: the card lines up with that.
    private func lookup(_ id: String) -> Found? {
        let parts = id.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3, let index = week.days.firstIndex(where: { $0.day == parts[0] })
        else { return nil }
        let day = week.days[index]
        let placed = placement(day)
        if parts[1] == "b", let block = day.blocks.first(where: { $0.id == parts[2] }) {
            let drawn = placed.blocks[block.id]
            return (index, y(drawn?.start ?? block.start), block, drawn, nil)
        }
        if let meeting = day.meetings.first(where: { $0.id == parts[2] }) {
            let top = placed.meetings[meeting.id]?.start ?? max(week.windowStart, meeting.start)
            return (index, y(top), nil, nil, meeting)
        }
        return nil
    }
}

/// Puts the card beside its block, measured, so it is whole inside what is on screen.
private struct WeekCardPlacement: Layout {
    let blockTop: CGFloat
    let columnStart: CGFloat
    let columnEnd: CGFloat
    let visible: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for card in subviews {
            let origin = WeekHover.cardOrigin(
                size: card.sizeThatFits(.unspecified), blockTop: blockTop,
                columnStart: columnStart, columnEnd: columnEnd, visible: visible
            )
            card.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                anchor: .topLeading, proposal: .unspecified
            )
        }
    }
}

/// Reports how far down the week's grid is scrolled, as a unit point a `defaultScrollAnchor` can
/// open at again. Only from macOS 15, which can read a scroll view's offset; before that Back to
/// week opens the week at the top.
private struct WeekScrollMemory: ViewModifier {
    let record: (UnitPoint) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: UnitPoint.self) { geometry in
                let insets = geometry.contentInsets.top + geometry.contentInsets.bottom
                let room = geometry.contentSize.height + insets - geometry.containerSize.height
                let down = geometry.contentOffset.y + geometry.contentInsets.top
                return UnitPoint(x: 0, y: room > 0 ? min(1, max(0, down / room)) : 0)
            } action: { _, anchor in
                record(anchor)
            }
        } else {
            content
        }
    }
}

// MARK: - E6 helpers

private extension View {
    /// A block or a chip rising a point or two off the grid with a soft shadow under it. Under
    /// Reduce Motion it stays put and only the shadow fades in.
    func lifted(
        _ isLifted: Bool, by rise: CGFloat, shadow: Double, radius: CGFloat, y: CGFloat, reduceMotion: Bool
    ) -> some View {
        self
            .shadow(color: .black.opacity(isLifted ? shadow : 0), radius: radius, y: y)
            .offset(y: isLifted && !reduceMotion ? -rise : 0)
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: isLifted)
    }
}

/// The pointing hand over something that opens a day, as a link would show. Pushed on entering
/// and popped on leaving, or when the view goes while the pointer is still on it.
struct PointingHandCursor: ViewModifier {
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside, !pushed {
                    NSCursor.pointingHand.push()
                    pushed = true
                } else if !inside, pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}
