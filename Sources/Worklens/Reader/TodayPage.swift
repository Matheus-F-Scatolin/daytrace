import AppKit
import SwiftUI
import WorklensCore

/// The Today page, and nothing else on it: the day, three facts, and the waterfall of where the
/// active time went (reader redesign).
struct TodayPage: View {
    @ObservedObject var model: AppModel
    /// D2: ‹ › or ← → pressed on the newest or oldest day nudges the title. The reader window
    /// owns it, because its keyboard shortcuts bump it too.
    var nudge: Binding<ReaderNudge> = .constant(ReaderNudge())
    /// E7: the once-only "← → to change day" hint. The window owns it, because its arrow keys
    /// put it away.
    var arrowHint: Binding<Bool> = .constant(false)
    /// E2: the chart has the keyboard, and ← → are moving between its bars. The window owns it,
    /// because its own ← → step days and must stand aside meanwhile.
    var chartHasKeys: Binding<Bool> = .constant(false)
    /// The longest focus block is being pointed at above the chart, which lights its bar.
    @State private var litFocus = false
    /// The chart has a card that Esc closes, so Back to week's Esc waits its turn.
    @State private var chartHasEscape = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            page(
                plotHeight: CGFloat(ReaderLayout.plotHeight(page: Double(geometry.size.height))),
                roomUnderPlot: CGFloat(ReaderLayout.roomUnderPlot(page: Double(geometry.size.height)))
            )
        }
        // E7: floats over the page's foot and takes no room, so nothing moves as it fades.
        .overlay(alignment: .bottom) {
            if arrowHint.wrappedValue {
                ReaderArrowHintCapsule()
                    .padding(.bottom, 12)
                    .transition(Theme.Motion.transition(
                        .opacity.combined(with: .offset(y: 4)), reduceMotion: reduceMotion
                    ))
            }
        }
        // Back to week, on a day a click on Weeks opened: at the page's top left, over the page
        // rather than in it, so the date never moves as it comes and goes.
        .overlay(alignment: .topLeading) {
            if offersBackToWeek {
                ReturnCapsule(title: ReaderShellCopy.backToWeek, pointsBack: true, key: "Esc") { model.backToWeek() }
                    .padding(.top, 14)
                    .padding(.leading, 20)
                    .transition(Theme.Motion.transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.6, anchor: .leading).combined(with: .opacity),
                            removal: .scale(scale: 0.8, anchor: .leading).combined(with: .opacity)
                        ),
                        reduceMotion: reduceMotion
                    ))
            }
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: offersBackToWeek)
        // Esc closes an open card first, then goes back to the week. Not over Settings, nor while
        // the tour is walking you through the pages.
        .background(ReaderEscape(isActive: offersBackToWeek && model.settingsSection == nil) {
            guard !chartHasEscape, model.tour.state == nil else { return false }
            model.backToWeek()
            return true
        })
        .task(id: hasChart) { await offerArrowHint() }
    }

    private func page(plotHeight: CGFloat, roomUnderPlot: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                if let chart = model.readerDocument?.waterfall {
                    VStack(spacing: 12) {
                        // G4: said once, on the first Today you see after your first summary.
                        if model.firstSummaryJustArrived, !model.isShowingSampleWeek, isToday {
                            FirstSummaryArrivedLine()
                        }
                        TodayFacts(chart: chart, litFocus: $litFocus) {
                            guard let index = chart.focusBar else { return }
                            model.openTodayDetail(day: dayKey, chart: chart, index: index, marksFocus: true)
                        }
                        // Its card hangs over the chart.
                        .zIndex(1)
                        WaterfallChart(
                            chart: chart, dayKey: dayKey, plotHeight: plotHeight, roomUnderPlot: roomUnderPlot,
                            stands: { model.readerBarsStand }, rose: { model.readerBarsStand = true },
                            litBar: litFocus ? chart.focusBar : nil, keysTaken: chartHasKeys,
                            escapeTaken: $chartHasEscape,
                            openBar: $model.readerOpenBar,
                            readBar: model.todayDetail?.day == dayKey ? model.todayDetail?.index : nil,
                            openDetail: { index, landing, app in
                                model.openTodayDetail(
                                    day: dayKey, chart: chart, index: index, landing: landing, keptApp: app)
                            }
                        )
                            // E1: the bars morph from one day to the next; under Reduce Motion
                            // the chart is a new one each day, crossfading in place.
                            .id(reduceMotion ? dayKey : "")
                            .transition(.opacity)
                            .tourAnchor(.timeline)
                            .padding(.top, 30)
                            // E4: screenshots still waiting for a summary, and what is in the way.
                            // Hung under the labels, taking no room: it fades, and nothing moves.
                            .background(alignment: .bottom) { waitingUnderChart }
                    }
                    .animation(reduceMotion ? Theme.Motion.crossfade : nil, value: dayKey)
                    .readerTurningDim(model.readerIsTurning)
                    .transition(.opacity)
                } else if building {
                    // E7: the page's own shape while it builds, not a spinner.
                    ReaderSkeleton(place: .today, showsTitle: false, plotHeight: plotHeight)
                        .transition(.opacity)
                } else if model.waitingForFirstSummary, isToday {
                    FirstSummaryWaitingPage(model: model, showsHeading: false)
                } else if let waiting, waiting.pending > 0 {
                    // E4: nothing is drawn because nothing is summarized yet, not because
                    // nothing was recorded.
                    ReaderWaitingEmpty(waiting: waiting) { model.openSettings($0) }
                        .padding(.top, 80)
                        .transition(.opacity)
                } else {
                    EmptyPageLines(
                        title: ReaderShellCopy.nothing(.day(dayKey)),
                        detail: model.readerEmptyDetail(for: model.readerDocument?.selection)
                    )
                    .padding(.top, 80)
                    .transition(.opacity)
                }
            }
            // E7: the built page crossfades in over its skeleton.
            .animation(
                reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderLoading.contentFade),
                value: contentPhase
            )
            .frame(maxWidth: ReaderTheme.columnWidth)
            .padding(.top, 26)
            .padding(.horizontal, 28)
            // Room to scroll to the waiting line in a short window; what is above stays put.
            .padding(.bottom, underChart == nil ? 36 : 84)
            .frame(maxWidth: .infinity)
        }
    }

    private var offersBackToWeek: Bool {
        ReaderTodayLink.offersBackToWeek(model.readerBackToWeek, day: day)
    }

    private var hasChart: Bool { model.readerDocument?.waterfall != nil }

    /// E4: the open day's waiting and on-hold counts, with their cause.
    private var waiting: ReaderWaiting? { model.readerWaiting(for: day) }

    /// The waiting line under a drawn chart, when it has something worth saying there.
    private var underChart: ReaderWaiting? {
        guard hasChart, let waiting, waiting.showsUnderChart else { return nil }
        return waiting
    }

    private var waitingUnderChart: some View {
        Color.clear.frame(height: 0).overlay(alignment: .top) {
            if let underChart {
                ReaderWaitingLine(waiting: underChart) { model.openSettings($0) }
                    .padding(.top, 22)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.crossfade, value: underChart == nil)
    }

    /// Which of its three states the page is in, so a change between them crossfades.
    private var contentPhase: Int {
        hasChart ? 0 : building ? 1 : (waiting?.pending ?? 0) > 0 ? 3 : 2
    }

    /// E7: another page is being built than the one up, so the skeleton stands in. The minute's
    /// rebuild of the open day is not that: its waiting line or empty sentence stays put.
    private var building: Bool {
        ReaderLoading.showsSkeleton(
            loading: model.readerLoading, onScreen: model.readerDocument?.selection,
            selected: model.readerSelection
        )
    }

    /// The first time a day's chart is up, the arrow hint fades in, stays three seconds and
    /// fades out. It is claimed at once, so it never comes back, whatever happens next.
    private func offerArrowHint() async {
        guard hasChart, model.readerClaimsArrowHint() else { return }
        try? await Task.sleep(for: .seconds(ReaderArrowHint.delay))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderArrowHint.fadeIn)) {
            arrowHint.wrappedValue = true
        }
        try? await Task.sleep(for: .seconds(ReaderArrowHint.visible))
        withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderArrowHint.fadeOut)) {
            arrowHint.wrappedValue = false
        }
    }

    /// The day on screen. E1: the page's own day once it is built, so the title turns together
    /// with the chart rather than ahead of it while the next page builds.
    private var day: String? {
        if case let .day(day)? = model.readerDocument?.selection { return day }
        switch model.readerSelection {
        case let .day(day)?: return day
        default: return model.readerFocusDay
        }
    }

    private var dayKey: String { day ?? "" }

    private var isToday: Bool { day == nil || day == DayBoundaries.dayString(Date()) }

    private var header: some View {
        VStack(spacing: 2) {
            todayLine
            dateLine
        }
    }

    /// E3: `Today` or `Yesterday` above the date, and Back to today on any other day. Always
    /// its own height, so the capsule popping in never moves the date under it.
    private var todayLine: some View {
        // One way back at a time: on a day Weeks opened, that is Back to week.
        let offersBack = !offersBackToWeek && model.readerOffersBackToToday(from: day)
        let eyebrow = day.flatMap {
            ReaderTodayLink.eyebrow(day: $0, today: DayBoundaries.dayString(Date()))
        }
        return HStack(spacing: 6) {
            if let eyebrow {
                Text(eyebrow)
                    .font(ReaderTheme.Size.chip.weight(.semibold))
                    .foregroundStyle(ReaderTheme.accentInk)
                    .id(eyebrow)
                    .transition(.opacity)
            }
            if offersBack {
                ReturnCapsule(title: ReaderShellCopy.backToToday, key: "T") { model.showToday() }
                    .transition(Theme.Motion.transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.6).combined(with: .opacity),
                            removal: .scale(scale: 0.8).combined(with: .opacity)
                        ),
                        reduceMotion: reduceMotion
                    ))
            }
        }
        .frame(minHeight: 22)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: offersBack)
        .animation(Theme.Motion.crossfade, value: eyebrow)
    }

    private var dateLine: some View {
        HStack(spacing: 6) {
            // ⌘← is "previous day", which is one step further down a newest-first list.
            ReaderChevron(
                systemName: "chevron.left", label: ReaderShellCopy.previousDay, key: "\u{2190}",
                enabled: model.canStepReader(by: 1), atEnd: { nudge.wrappedValue.bump(step: 1) }
            ) { model.stepReader(by: 1) }
            ReaderTurningTitle(
                key: dayKey,
                text: day.map { ReaderShellCopy.dayTitle($0, locale: .autoupdatingCurrent) } ?? "",
                size: 34, kerning: -0.5
            )
                .readerNudge(nudge.wrappedValue)
                .accessibilityAddTraits(.isHeader)
                .readerCalendarTitle(model)
                // As wide as the widest date, so ‹ › stay under the pointer from day to day.
                .frame(minWidth: TodayTitleSlot.width(size: 34, kerning: -0.5, locale: .autoupdatingCurrent))
            ReaderChevron(
                systemName: "chevron.right", label: ReaderShellCopy.nextDay, key: "\u{2192}",
                enabled: model.canStepReader(by: -1), atEnd: { nudge.wrappedValue.bump(step: -1) }
            ) { model.stepReader(by: -1) }
        }
        // I7: the sample says so beside its date, not only in the ribbon above; past the chevron,
        // so it moves neither.
        .overlay(alignment: .trailing) {
            // A point at the line's end, which the pill starts from.
            Color.clear.frame(width: 0).overlay(alignment: .leading) {
                if model.isShowingSampleWeek { SamplePill().padding(.leading, 8).fixedSize() }
            }
        }
    }
}

/// The waterfall, drawn by hand: five (or six) floating bars, dotted connectors between their
/// tops, faint gridlines, and a tooltip on hover or keyboard focus. Swift Charts could
/// place the bars, but not the dotted connectors or a tooltip that sits beside its bar.
///
/// E2: the whole column is the target, not the bar, so crossing a gap or a one-point bar never
/// drops the tooltip. It fades in once, then glides from bar to bar while the other bars dim.
/// A click opens the bar in the detail window (Today detail A, `TodayDetailWindow`); a bar Weeks
/// opened is pinned until the pointer moves to another, or Esc or a click closes it. Tab brings the
/// keyboard here, and then ← → move between bars and Return opens one; a click never does, so
/// ← → go on stepping days after it.
struct WaterfallChart: View {
    let chart: Waterfall
    /// Changes when the day does: the bars spring to the new day's heights (E1).
    let dayKey: String
    /// As tall as the window allows (`ReaderLayout.plotHeight`).
    let plotHeight: CGFloat
    /// What the window shows under the plot, which the hover card stays inside.
    let roomUnderPlot: CGFloat
    /// Called as the bars rise, so they rise once per opening of the window.
    let rose: () -> Void
    /// Read as the chart appears: the window can keep this view while it is closed.
    let stands: () -> Bool
    /// The bar the longest focus block is in, while that fact is pointed at.
    let litBar: Int?
    /// E2: true while the chart has the keyboard, so the window leaves ← → to it rather than
    /// stepping days.
    let keysTaken: Binding<Bool>
    /// True while Esc closes a card here or gives the arrows back, so the page leaves the key to it.
    let escapeTaken: Binding<Bool>
    /// E6: a bar to pin open once this day is drawn, from a click on Weeks.
    let openBar: Binding<WaterfallFocus?>
    /// UX 20: the bar the detail window is on, softly marked while that window is open.
    let readBar: Int?
    /// Today detail A: a click on a bar, or Return on one, opens it in the detail window. From a
    /// bar Weeks pinned it also hands over the stretch clicked there and the app inside Others.
    let openDetail: (Int, WaterfallFocus.Stretch?, String?) -> Void

    /// The column under the pointer, or the keyboard's.
    @State private var hot: Int?
    /// The column Weeks pinned open.
    @State private var pinned: Int?
    /// Where the pointer was, on screen, when that bar was pinned. A pointer that has not moved
    /// since says nothing about which bar you want.
    @State private var pinnedAt = NSPoint.zero
    /// The bar the tooltip is drawn at. It outlives `opened` so the card fades out where it
    /// was rather than vanishing, and it is one view throughout so it glides instead of
    /// reappearing at the next bar. Kept as the bar, so a refresh that moves it moves the card.
    @State private var shown: Shown?
    @State private var tipVisible = false
    @State private var pointerInPlot = false
    /// The bar the mouse is held on. It dips, and opens when the mouse is let go on it.
    @GestureState private var pressed: Int?
    /// E6: the app picked out in the pinned Others bar's list, when Weeks opened it for an app
    /// that is inside Others on this day.
    @State private var highlight: String?
    /// UX 26: the block or meeting clicked on Weeks, which the pinned card leads with.
    @State private var landing: WaterfallFocus.Stretch?
    /// The keyboard reached the chart (Tab), rather than a click: only then the focus ring.
    @State private var keyboardFocus = false
    @State private var risen: Bool
    /// #357: on the tour's "One bar, opened up" stop the first bar's tooltip is pinned open,
    /// so the stop shows what it says without anybody having to find the bar with the pointer.
    @ObservedObject private var tour = AppModel.shared.tour
    @Environment(\.readerOverlayOpen) private var overlayOpen
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// I3: a frame of the README's hero loop, set only by `render-demo`.
    @Environment(\.demoFrame) private var demo

    private let axisWidth: CGFloat = 34

    private struct Shown: Equatable {
        var index: Int
        var step: Waterfall.Step
    }

    /// What the columns hold: when it changes, the open bar is looked for again.
    private struct Slots: Equatable {
        var day: String
        var steps: [Waterfall.Step]
    }

    init(
        chart: Waterfall, dayKey: String, plotHeight: CGFloat, roomUnderPlot: CGFloat, stands: @escaping () -> Bool, rose: @escaping () -> Void,
        litBar: Int?, keysTaken: Binding<Bool>, escapeTaken: Binding<Bool>, openBar: Binding<WaterfallFocus?>,
        readBar: Int?, openDetail: @escaping (Int, WaterfallFocus.Stretch?, String?) -> Void
    ) {
        self.chart = chart
        self.dayKey = dayKey
        self.plotHeight = plotHeight
        self.roomUnderPlot = roomUnderPlot
        self.rose = rose
        self.litBar = litBar
        self.keysTaken = keysTaken
        self.escapeTaken = escapeTaken
        self.openBar = openBar
        self.readBar = readBar
        self.openDetail = openDetail
        self.stands = stands
        _risen = State(initialValue: stands())
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geometry in
                plot(width: geometry.size.width - axisWidth)
                    .offset(x: axisWidth)
            }
            .frame(height: plotHeight)
            // Above the labels, so a tooltip that reaches below the plot stays on top.
            .zIndex(1)
            labels
                .padding(.leading, axisWidth)
        }
        // E1: the rise plays once per opening of the window. After that the bars are standing
        // already when Today comes back from Weeks, and a day turning morphs them.
        .task { await rise() }
        .task(id: openBar.wrappedValue?.day == dayKey ? dayKey : "") { await pinFromWeeks() }
        .onChange(of: Slots(day: dayKey, steps: steps)) { old, new in
            guard old.day == new.day else {
                hot = nil
                pinned = nil
                if let request = openBar.wrappedValue, request.day != new.day { openBar.wrappedValue = nil }
                return
            }
            // The same day read again: what was open stays open, on the same bar.
            hot = follow(hot, from: old.steps)
            pinned = follow(pinned, from: old.steps)
        }
        // `initial`: a chart that arrives with a bar already open (the tour's "Your day" stop,
        // reached before the chart was drawn) shows its card too; only a change used to.
        .onChange(of: opened, initial: true) { old, new in present(new, from: old) }
        // The picked-out row belongs to the bar Weeks opened, and goes when that bar does.
        .onChange(of: pinned) { old, new in
            if old != nil, new == nil { dropFocus() }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                // Only Tab takes ← → from the days. A click opens a bar, and a window that has just
                // come to the front can hand the chart the focus with nothing pressed.
                // The focus can arrive once a quick Tab is already up again, so its key-up counts too.
                let key = NSApp.currentEvent.flatMap { event in
                    (event.type == .keyDown || event.type == .keyUp)
                        && !event.modifierFlags.contains(.command) ? event.keyCode : nil
                }
                guard Waterfall.takesKeys(focusedBy: key) else {
                    focused = false
                    return
                }
                // The first bar opens, so there is something to move from, and the ring shows.
                keysTaken.wrappedValue = true
                keyboardFocus = true
                if hot == nil, pinned == nil, !steps.isEmpty { hot = 0 }
            } else {
                keysTaken.wrappedValue = false
                keyboardFocus = false
                if pinned == nil, !pointerInPlot { hot = nil }
            }
        }
        // A closed window keeps its views, and with them the focus Tab gave, so it would open again
        // with the ring up and the arrows taken.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notice in
            guard (notice.object as? NSWindow)?.identifier?.rawValue == AppModel.readerWindowID else { return }
            focused = false
        }
        .onDisappear { keysTaken.wrappedValue = false }
    }

    private var steps: [Waterfall.Step] { chart.steps }

    /// The bar that was at `index` before the day was read again.
    private func follow(_ index: Int?, from old: [Waterfall.Step]) -> Int? {
        guard let index, old.indices.contains(index) else { return nil }
        return chart.index(following: old[index])
    }

    private var tourOpens: Bool { tour.state?.stop == .timeline }

    /// The bar whose tooltip is open: `momentIndex` while the tour is on its stop, else the
    /// pinned one, else the one under the pointer or the keyboard.
    private var opened: Int? {
        tourOpens ? chart.momentIndex : (pinned ?? hot)
    }
    private var scale: CGFloat { CGFloat(chart.scaleMinutes) }

    /// The bar being read: the open one, or the hero frame's pinned bar while `render-demo` draws
    /// one (I3).
    private var reading: Int? { demo != nil ? demo?.pinnedBar : opened }

    /// Where the tooltip and its band are drawn: `shown`, or the hero frame's pinned bar. A
    /// rendered frame never runs `present`, so it is read straight from the frame.
    private var tipBar: Int? {
        guard demo == nil else { return demo?.pinnedBar }
        return shown.map { chart.index(following: $0.step) ?? $0.index }
    }
    private var tipShows: Bool { demo != nil || tipVisible }

    /// How far bar `index` stands, 0 to 1: animated from `risen`, or stepped by a hero frame.
    private func height(_ index: Int) -> CGFloat {
        demo.map { CGFloat(HeroLoop.barRise(index: index, elapsed: $0.elapsed)) } ?? (risen ? 1 : 0)
    }

    private func y(_ minutes: Int) -> CGFloat { plotHeight - CGFloat(minutes) / scale * plotHeight }

    /// Whether bar `index` is the one being read; the rest dim while one is.
    private func dims(_ index: Int) -> Bool { reading != nil && reading != index }

    private func plot(width: CGFloat) -> some View {
        let gap = width / CGFloat(max(1, steps.count))
        let barWidth = gap * 0.56
        let inset = (gap - barWidth) / 2
        return ZStack(alignment: .topLeading) {
            ForEach(chart.ticks, id: \.self) { tick in
                Rectangle()
                    .fill(tick == 0 ? ReaderTheme.faint.opacity(0.6) : ReaderTheme.line)
                    .frame(width: width, height: 1)
                    .offset(y: y(tick))
                    .transition(.opacity.animation(Theme.Motion.crossfade))
                Text(chart.tickLabel(tick))
                    .font(ReaderTheme.Size.chip)
                    .monospacedDigit()
                    .foregroundStyle(ReaderTheme.faint)
                    // `1h 30m` is wider than the axis, and runs out over the page's margin.
                    .fixedSize()
                    .frame(width: axisWidth - 10, alignment: .trailing)
                    .offset(x: -axisWidth, y: y(tick) - 7)
                    .transition(.opacity.animation(Theme.Motion.crossfade))
                    .accessibilityHidden(true)
            }
            // The bar the longest focus block is in, while the fact above is pointed at.
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                .fill(ReaderTheme.active)
                .frame(width: gap, height: plotHeight + 10)
                .offset(x: CGFloat(chart.focusBar ?? 0) * gap, y: -6)
                .opacity(litBar == nil ? 0 : 0.55)
                .animation(Theme.Motion.crossfade, value: litBar)
                .accessibilityHidden(true)
            // UX 20: the bar the detail window is on, fainter, and not under the tooltip's own band.
            ZStack(alignment: .topLeading) {
                if let readBar {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                        .fill(ReaderTheme.active)
                        .frame(width: gap, height: plotHeight + 10)
                        .offset(x: CGFloat(readBar) * gap, y: -6)
                        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: readBar)
                        .opacity(tipShows && tipBar == readBar ? 0 : 0.3)
                        .animation(Theme.Motion.crossfade, value: tipShows && tipBar == readBar)
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.crossfade, value: readBar == nil)
            .accessibilityHidden(true)
            // E2: a soft band behind the column being read, sliding with the tooltip.
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                .fill(ReaderTheme.active)
                .frame(width: gap, height: plotHeight + 10)
                .offset(x: CGFloat(tipBar ?? 0) * gap, y: -6)
                // It glides with the card; under Reduce Motion it jumps, as the card does, rather
                // than taking the dimming's crossfade as a slide.
                .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: tipBar)
                .opacity(tipShows ? 0.55 : 0)
                .accessibilityHidden(true)
            // E1: by slot, not by app, so slot i springs from yesterday's height to today's.
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index < steps.count - 1 {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 0))
                        path.addLine(to: CGPoint(x: gap - barWidth, y: 0))
                    }
                    .stroke(ReaderTheme.faint, style: StrokeStyle(lineWidth: 1.5, dash: [1.5, 3]))
                    .frame(width: gap - barWidth, height: 1)
                    .offset(x: CGFloat(index) * gap + inset + barWidth, y: y(step.to))
                    .opacity(height(index) * (reading == nil ? 1 : 0.4))
                    .accessibilityHidden(true)
                }
                bar(step, index: index)
                    .frame(width: barWidth, height: max(1, CGFloat(step.minutes) / scale * plotHeight))
                    .offset(x: CGFloat(index) * gap + inset, y: y(step.to))
            }
        }
        .frame(width: width, height: plotHeight, alignment: .topLeading)
        // E1: bars, connectors and gridlines spring to the new day together.
        .animation(reduceMotion ? nil : ReaderMotion.barMorph.animation, value: dayKey)
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: opened)
        // E2: the whole column answers the pointer, gaps included.
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(point):
                pointerInPlot = true
                let index = column(at: point.x, gap: gap)
                if let held = pinned {
                    let now = NSEvent.mouseLocation
                    let travelled = hypot(now.x - pinnedAt.x, now.y - pinnedAt.y)
                    guard Waterfall.releasesPin(held, column: index, travelled: Double(travelled)) else { return }
                    pinned = nil
                }
                if hot != index { hot = index }
            case .ended:
                pointerInPlot = false
                if pinned == nil, !(focused && keyboardFocus) { hot = nil }
            }
        }
        // Today detail A: a click reads the bar in its own window rather than unfolding every
        // summary inside the card. A card Weeks pinned lets go, since the window says more.
        // Held, the bar dips, as a button does; let go anywhere but on it and nothing opens. The
        // click takes no keyboard focus, so ← → go on stepping days.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($pressed) { drag, held, _ in
                    held = pressedColumn(drag, width: width, gap: gap)
                }
                .onEnded { drag in
                    guard let index = pressedColumn(drag, width: width, gap: gap) else { return }
                    keyboardFocus = false
                    focused = false
                    open(index)
                }
        )
        .modifier(PointingHandCursor())
        .overlay(alignment: .topLeading) {
            if let index = tipBar, steps.indices.contains(index) {
                let step = steps[index]
                // A bar Weeks pinned wears the hover card, held still: the same lines, cut the
                // same way, with no ring or footer. The detail window is where the rest is read.
                BesideBar(
                    leading: CGFloat(index) * gap + inset, width: barWidth,
                    top: min(y(step.to), plotHeight - 120), bottom: plotHeight + roomUnderPlot - 8
                ) {
                    ReaderMorphingTooltip(id: step.id, pinned: false) { tooltip(step) }
                        // #351, G1: the opened bar's tooltip is part of the day's stop, so the cut-out
                        // takes it in too rather than leaving it under the dim. One view throughout,
                        // so the anchor the tour measures never comes and goes under it.
                        .tourAnchor(tourOpens && index == chart.momentIndex ? .timeline : nil)
                        // It never takes the pointer, pinned or not. Its own hover area sat over the
                        // next column, below its bar: the plot heard the pointer leave there, so the
                        // card faded out and in between bars instead of gliding.
                        .allowsHitTesting(false)
                        .opacity(tipShows ? 1 : 0)
                }
            }
        }
        // The same day read again: bars and the open card settle to the new numbers. A day turning
        // has its own spring, nearer the bars, which wins there.
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout), value: steps)
        // Not under ⌘F or the month, which have the keyboard.
        .focusable(!overlayOpen)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(by: -1) }
        .onKeyPress(.rightArrow) { move(by: 1) }
        .onKeyPress(.return) { openFromKeyboard() }
        .onKeyPress(.space) { openFromKeyboard() }
        // The same test as the Esc below, so the page knows when the key is spoken for.
        .onChange(of: pinned != nil || focused, initial: true) { _, takes in
            escapeTaken.wrappedValue = takes
        }
        .onDisappear { escapeTaken.wrappedValue = false }
        // Esc, and a click outside the chart, close a pinned tooltip and hand the arrows back to
        // the window, so ← → step days again.
        .background(PinnedTooltipDismissal(isActive: pinned != nil || focused) { escape in
            if escape {
                guard pinned != nil || hot != nil || focused else { return false }
                pinned = nil
                hot = nil
                focused = false
                return true
            }
            if !pointerInPlot {
                pinned = nil
                hot = nil
                focused = false
            }
            return false
        })
        .accessibilityElement(children: .contain)
        .accessibilityHint(String(
            localized: "Left and right arrows move between bars; Return opens one in its own window.",
            comment: "VoiceOver hint on the Today chart"
        ))
    }

    /// The column a press began on, while the pointer is still over it.
    private func pressedColumn(_ drag: DragGesture.Value, width: CGFloat, gap: CGFloat) -> Int? {
        let plot = CGRect(x: 0, y: 0, width: width, height: plotHeight)
        guard !steps.isEmpty, plot.contains(drag.location) else { return nil }
        let index = column(at: drag.startLocation.x, gap: gap)
        return column(at: drag.location.x, gap: gap) == index ? index : nil
    }

    private func column(at x: CGFloat, gap: CGFloat) -> Int {
        chart.column(atX: Double(x), width: Double(gap) * Double(steps.count)) ?? 0
    }

    /// The tooltip arriving fades in where it lands; one moving between bars glides there with
    /// the band, and one leaving fades out where it was.
    private func present(_ new: Int?, from old: Int?) {
        guard let new, steps.indices.contains(new) else {
            withAnimation(Theme.Motion.crossfade) { tipVisible = false }
            return
        }
        let bar = Shown(index: new, step: steps[new])
        if old == nil || !tipVisible {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { shown = bar }
            withAnimation(Theme.Motion.crossfade) { tipVisible = true }
        } else {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select)) { shown = bar }
        }
    }

    private func pin(_ index: Int) {
        hot = index
        pinned = index
        pinnedAt = NSEvent.mouseLocation
    }

    /// E6: Weeks asked for a bar on this day. It opens a moment after the day is drawn, beside a
    /// bar that is already standing.
    ///
    /// The request is cleared only after the pin. This task's id is the request, so clearing it
    /// first cancelled the task during its wait, and the day opened with nothing pinned.
    private func pinFromWeeks() async {
        guard let request = openBar.wrappedValue, request.day == dayKey else { return }
        guard let found = chart.bar(for: request) else {
            openBar.wrappedValue = nil
            return
        }
        if reduceMotion { await Task.yield() } else { try? await Task.sleep(for: .seconds(ReaderMotion.pinDelay)) }
        guard !Task.isCancelled, openBar.wrappedValue == request else { return }
        pin(found.index)
        highlight = found.highlight
        landing = request.stretch
        openBar.wrappedValue = nil
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard let next = chart.bar(from: pinned ?? hot, by: offset) else { return .ignored }
        keyboardFocus = true
        if pinned != nil {
            if pinned != next { dropFocus() }
            pinned = next
            pinnedAt = NSEvent.mouseLocation
        }
        hot = next
        return .handled
    }

    /// Return or Space on the chart: the bar under the keyboard, in the detail window.
    private func openFromKeyboard() -> KeyPress.Result {
        guard !steps.isEmpty else { return .ignored }
        keyboardFocus = true
        open(pinned ?? hot ?? 0)
        return .handled
    }

    /// Opens a bar in the detail window. The one Weeks pinned lets go, and takes along what was
    /// clicked there (UX 26).
    private func open(_ index: Int) {
        let focus = pinned == index ? (landing, highlight) : (nil, nil)
        pinned = nil
        openDetail(index, focus.0, focus.1)
    }

    private func dropFocus() {
        highlight = nil
        landing = nil
    }

    private func bar(_ step: Waterfall.Step, index: Int) -> some View {
        ReaderFill(color: fill(step), radius: ReaderTheme.Radius.chip)
            .overlay {
                if step.kind == .meetings {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.faint, lineWidth: 1.5)
                }
            }
            // A slot that holds another app now crossfades to its colour.
            .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: step.id)
            .scaleEffect(x: 1, y: height(index), anchor: .bottom)
            .animation(
                reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: ReaderMotion.riseDuration)
                    .delay(Double(index) * ReaderMotion.riseStagger),
                value: risen
            )
            .scaleEffect(Theme.Motion.pressScale(pressed == index, reduceMotion: reduceMotion), anchor: .bottom)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: pressed)
            .opacity(dims(index) ? (step.kind == .meetings ? 0.8 : 0.42) : 1)
            .overlay {
                if focused, keyboardFocus, opened == index {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.block).stroke(ReaderTheme.accent, lineWidth: 2).padding(-2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(step.name), \(Waterfall.duration(step.minutes))")
            .accessibilityValue(sentence(step) ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(index) }
    }

    private func fill(_ step: Waterfall.Step) -> Color {
        switch step.kind {
        case .app: return Color(hex: step.colorHex ?? AppPalette.hex(forApp: step.name))
        case .others: return ReaderTheme.others
        case .meetings: return ReaderTheme.surface
        case .waiting: return ReaderTheme.waiting
        case .total: return ReaderTheme.totalBar
        }
    }

    private func sentence(_ step: Waterfall.Step) -> String? {
        step.kind == .total
            ? chart.dayRange(timeZone: .current, locale: .autoupdatingCurrent) : chart.sentence(for: step)
    }

    /// UX 26: the block or meeting clicked on Weeks, and what you were doing in it, for the bar it
    /// pinned.
    private func lead(_ step: Waterfall.Step) -> (time: String, text: String?)? {
        guard let landing, let pinned, steps.indices.contains(pinned), steps[pinned].id == step.id else { return nil }
        let request = WaterfallDetailRequest(
            day: dayKey, chart: chart, index: pinned, landing: landing, keptApp: highlight)
        return (
            landing.heading(timeZone: .current, locale: .autoupdatingCurrent),
            landing.text ?? request.detail.flatMap(request.landed(in:))?.text
        )
    }

    private func tooltip(_ step: Waterfall.Step) -> some View {
        let lead = lead(step)
        // What the lead says is not said twice.
        let summary = chart.summary(for: step).flatMap { $0 == lead?.text ? nil : $0 }
        return ReaderTooltip(
            title: step.name,
            value: Waterfall.duration(step.minutes),
            lead: lead,
            // Waiting explains itself in three sentences, so it wraps like an app's summary.
            detail: step.kind == .waiting ? sentence(step) : summary,
            rows: chart.rows(for: step),
            // Total: when the day started and ended. The three facts are above the chart already.
            sentences: step.kind == .waiting ? [] : sentence(step).map { [$0] } ?? [],
            // I2: two or three of the app's summaries, in the order you did them.
            moments: chart.moments(for: step).filter { $0.text != lead?.text }.map {
                (Format.clock($0.start, timeZone: .current, locale: .autoupdatingCurrent), $0.text)
            },
            highlightedRow: step.kind == .others ? highlight : nil,
            showsWholeDetail: tourOpens || step.kind == .waiting,
            // The card around it is the morphing one, which crossfades this content between bars.
            chrome: false
        )
    }

    private var labels: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 1) {
                    Text(step.name)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.text)
                        .lineLimit(2)
                        .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: step.id)
                    Text(Waterfall.duration(step.minutes))
                        .font(ReaderTheme.Size.small)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.muted)
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: step.minutes)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .opacity(dims(index) ? 0.5 : 1)
                .accessibilityHidden(true)
            }
        }
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: opened)
    }

    /// Bars start flat and rise, one after another, the first time a chart is up in this window.
    private func rise() async {
        guard !stands() else {
            risen = true
            return
        }
        rose()
        // Left standing by the window's last opening: flat again at once, not by falling, and with
        // nothing open.
        if risen {
            hot = nil
            pinned = nil
            var flat = Transaction()
            flat.disablesAnimations = true
            withTransaction(flat) { risen = false }
        }
        if !reduceMotion { try? await Task.sleep(for: .seconds(ReaderMotion.riseDelay)) }
        risen = true
    }
}

/// Sets the hover card beside its bar, on whichever side it fits at the width it has.
private struct BesideBar: Layout {
    let leading: CGFloat
    let width: CGFloat
    let top: CGFloat
    /// The card ends above this, sliding up only as much as it needs.
    let bottom: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let room = ProposedViewSize(bounds.size)
        for card in subviews {
            let size = card.sizeThatFits(room)
            let x = ChartTooltipPlacement.x(
                barLeading: Double(leading), barWidth: Double(width),
                cardWidth: Double(size.width), gap: 12, limit: Double(bounds.width)
            ).x
            let y = ChartTooltipPlacement.y(
                barTop: Double(top), cardHeight: Double(size.height), minY: 0, maxY: Double(bottom)
            )
            card.place(at: CGPoint(x: bounds.minX + CGFloat(x), y: bounds.minY + CGFloat(y)), proposal: room)
        }
    }
}

/// The room the date stands in: the widest it can be in this language, measured once.
@MainActor
private enum TodayTitleSlot {
    private static var measured: [String: CGFloat] = [:]

    static func width(size: CGFloat, kerning: CGFloat, locale: Locale) -> CGFloat {
        if let known = measured[locale.identifier] { return known }
        let plain = NSFont.systemFont(ofSize: size, weight: .medium)
        let font = plain.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        let widest = ReaderShellCopy.dayTitleSamples(locale: locale)
            .map { ($0 as NSString).size(withAttributes: [.font: font, .kern: kerning]).width }
            .max() ?? 0
        let width = widest.rounded(.up) + 4
        measured[locale.identifier] = width
        return width
    }
}

/// E2: while a tooltip is pinned, a click anywhere in the window or Esc closes it. A local
/// monitor, as Settings' Esc is, because a click on the page's plain background reaches no
/// SwiftUI view that could say so; the chart decides whether the click was its own.
private struct PinnedTooltipDismissal: NSViewRepresentable {
    let isActive: Bool
    /// `true` for Esc, `false` for a click (which the chart checks against the pointer). Returns
    /// whether Esc was used, so an Esc with nothing open goes on to whatever else wants it.
    let dismiss: (_ escape: Bool) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.update(isActive: isActive, takesEscape: !context.environment.readerOverlayOpen, dismiss: dismiss)
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.update(isActive: isActive, takesEscape: !context.environment.readerOverlayOpen, dismiss: dismiss)
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.update(isActive: false, takesEscape: false, dismiss: nil)
    }

    final class MonitorView: NSView {
        private var dismiss: ((Bool) -> Bool)?
        private var takesEscape = false
        private var monitor: Any?

        func update(isActive: Bool, takesEscape: Bool, dismiss: ((Bool) -> Bool)?) {
            self.dismiss = dismiss
            self.takesEscape = takesEscape
            if isActive, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    if event.type == .keyDown {
                        // One press, one layer, as in `ReaderEscape`.
                        guard self.takesEscape, event.keyCode == 53, !event.isARepeat,
                              event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                              !(window.firstResponder is NSText)
                        else { return event }
                        return self.dismiss?(true) == true ? nil : event
                    }
                    _ = self.dismiss?(false)
                    return event
                }
            } else if !isActive, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// E3: the capsule that takes you back to today from any other day; and the one that takes you
/// back to the week a click on Weeks opened this day from, its chevron pointing back. Weeks has it
/// too, for this week.
struct ReturnCapsule: View {
    let title: String
    var pointsBack = false
    /// The key that does the same, beside the words in the hover help.
    var key: String?
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if pointsBack { chevron("chevron.left") }
                Text(title)
                if !pointsBack { chevron("chevron.right") }
            }
            .font(ReaderTheme.Size.chip.weight(.medium))
            .foregroundStyle(ReaderTheme.text)
            .padding(.leading, pointsBack ? 9 : 10)
            .padding(.trailing, pointsBack ? 10 : 9)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(ReaderTheme.surface)
                    .shadow(color: ReaderTheme.tooltipShadow.opacity(hovered ? 1 : 0.6), radius: hovered ? 3 : 1.5, y: 1)
            )
            .overlay(Capsule().strokeBorder(ReaderTheme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(ReaderPressStyle(scale: 0.95))
        .onHover { hovered = $0 }
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
        // The key beside the words, as the rail's labels carry theirs.
        .help(key.map { "\(title)  \($0)" } ?? title)
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name)
            .font(ReaderTheme.Size.axis.weight(.semibold))
            .accessibilityHidden(true)
    }
}
