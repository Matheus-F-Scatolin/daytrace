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
    /// The chart has a card that Esc closes, so Back to week's Esc waits its turn.
    @State private var chartHasEscape = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                // E4: screenshots still waiting for a summary, and what is in the way. Folds away
                // when the count reaches nothing, and the chart slides up into its room.
                if hasChart, let waiting {
                    ReaderWaitingLine(waiting: waiting) { model.openSettings($0) }
                        .transition(.opacity)
                }
                if let chart = model.readerDocument?.waterfall {
                    VStack(spacing: 12) {
                        // G4: said once, on the first Today you see after your first summary.
                        if model.firstSummaryJustArrived, !model.isShowingSampleWeek, isToday {
                            FirstSummaryArrivedLine()
                        }
                        facts(chart)
                        WaterfallChart(
                            chart: chart, dayKey: dayKey, keysTaken: chartHasKeys,
                            escapeTaken: $chartHasEscape,
                            openBar: $model.readerOpenBar,
                            openDetail: { model.openTodayDetail(day: dayKey, chart: chart, index: $0) }
                        )
                            // E1: the bars morph from one day to the next; under Reduce Motion
                            // the chart is a new one each day, crossfading in place.
                            .id(reduceMotion ? dayKey : "")
                            .transition(.opacity)
                            .tourAnchor(.timeline)
                            .padding(.top, 30)
                    }
                    .animation(reduceMotion ? Theme.Motion.crossfade : nil, value: dayKey)
                    .readerTurningDim(model.readerIsTurning)
                    .transition(.opacity)
                } else if building {
                    // E7: the page's own shape while it builds, not a spinner.
                    ReaderSkeleton(place: .today, showsTitle: false)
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
                        title: ReaderShellCopy.todayNothing,
                        detail: model.readerEmptyDetail(for: model.readerDocument?.selection)
                    )
                    .padding(.top, 80)
                    .transition(.opacity)
                }
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: waiting == nil)
            // E7: the built page crossfades in over its skeleton.
            .animation(
                reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderLoading.contentFade),
                value: contentPhase
            )
            .frame(maxWidth: ReaderTheme.columnWidth)
            .padding(.top, 26)
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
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

    private var offersBackToWeek: Bool {
        ReaderTodayLink.offersBackToWeek(model.readerBackToWeek, day: day)
    }

    private var hasChart: Bool { model.readerDocument?.waterfall != nil }

    /// E4: the open day's waiting and on-hold counts, with their cause.
    private var waiting: ReaderWaiting? { model.readerWaiting(for: day) }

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
            // I7: the sample says so beside its date, not only in the ribbon above.
            if model.isShowingSampleWeek { SamplePill() }
            ReaderChevron(
                systemName: "chevron.right", label: ReaderShellCopy.nextDay, key: "\u{2192}",
                enabled: model.canStepReader(by: -1), atEnd: { nudge.wrappedValue.bump(step: -1) }
            ) { model.stepReader(by: -1) }
        }
    }

    private func facts(_ chart: Waterfall) -> some View {
        HStack(spacing: 28) {
            ForEach(chart.facts, id: \.label) { fact in
                HStack(spacing: 5) {
                    Text(fact.label).foregroundStyle(ReaderTheme.muted)
                    Text(fact.value)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.text)
                        // E1: 5h 12m rolls to 3h 48m as the day turns.
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: fact.value)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(ReaderTheme.Size.control)
    }
}

/// The waterfall, drawn by hand: five (or six) floating bars, dotted connectors between their
/// tops, faint two-hour gridlines, and a tooltip on hover or keyboard focus. Swift Charts could
/// place the bars, but not the dotted connectors or a tooltip that sits beside its bar.
///
/// E2: the whole column is the target, not the bar, so crossing a gap or a one-point bar never
/// drops the tooltip. It fades in once, then glides from bar to bar while the other bars dim.
/// A click opens the bar in the detail window (Today detail A, `TodayDetailWindow`); a bar Weeks
/// opened is pinned, and Esc or a click anywhere else closes it. With the chart focused, ← → move
/// between bars and Return opens one.
struct WaterfallChart: View {
    let chart: Waterfall
    /// Changes when the day does: the bars spring to the new day's heights (E1).
    let dayKey: String
    /// E2: true while the chart has the keyboard, so the window leaves ← → to it rather than
    /// stepping days.
    var keysTaken: Binding<Bool> = .constant(false)
    /// True while Esc closes a card here, so the page leaves the key to it.
    var escapeTaken: Binding<Bool> = .constant(false)
    /// E6: a bar to pin open once this day is drawn, from a click on Weeks.
    var openBar: Binding<WaterfallFocus?> = .constant(nil)
    /// Today detail A: a click on a bar, or Return on one, opens it in the detail window.
    var openDetail: (Int) -> Void = { _ in }

    /// The column under the pointer, or the keyboard's.
    @State private var hot: Int?
    /// The column a click (or Return) pinned open.
    @State private var pinned: Int?
    /// The column the tooltip is drawn at. It outlives `opened` so the card fades out where it
    /// was rather than vanishing, and it is one view throughout so it glides instead of
    /// reappearing at the next bar.
    @State private var shown: Int?
    @State private var tipVisible = false
    @State private var pointerInPlot = false
    /// The bar the mouse is held on. It dips, and opens when the mouse is let go on it.
    @GestureState private var pressed: Int?
    @State private var pointerOnTip = false
    /// E6: the app picked out in the pinned Others bar's list, when Weeks opened it for an app
    /// that is inside Others on this day.
    @State private var highlight: String?
    /// The keyboard reached the chart (Tab), rather than a click: only then the focus ring.
    @State private var keyboardFocus = false
    @State private var risen = false
    /// #357: on the tour's "One bar, opened up" stop the first bar's tooltip is pinned open,
    /// so the stop shows what it says without anybody having to find the bar with the pointer.
    @ObservedObject private var tour = AppModel.shared.tour
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// I3: a frame of the README's hero loop, set only by `render-demo`.
    @Environment(\.demoFrame) private var demo

    private let plotHeight: CGFloat = 300
    private let axisWidth: CGFloat = 34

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
        // E1: the rise plays once, when the chart arrives (the window opening, Today from Weeks);
        // a day turning after that morphs the bars instead.
        .task { await rise() }
        .task(id: openBar.wrappedValue?.day == dayKey ? dayKey : "") { await pinFromWeeks() }
        .onChange(of: dayKey) { _, day in
            hot = nil
            pinned = nil
            if let request = openBar.wrappedValue, request.day != day { openBar.wrappedValue = nil }
        }
        // `initial`: a chart that arrives with a bar already open (the tour's "Your day" stop,
        // reached before the chart was drawn) shows its card too; only a change used to.
        .onChange(of: opened, initial: true) { old, new in present(new, from: old) }
        // An unpinned card lets the pointer through, so it never hears the pointer leave it.
        .onChange(of: pinned) { old, new in
            if new == nil { pointerOnTip = false }
            // The picked-out row belongs to the bar Weeks opened, and goes when that bar does.
            if old != nil { highlight = nil }
        }
        .onChange(of: focused) { _, isFocused in
            keysTaken.wrappedValue = isFocused
            if isFocused {
                // Focus that did not come with the pointer over the chart came from Tab: it
                // opens the first bar, so there is something to move from, and shows the ring.
                keyboardFocus = !pointerInPlot
                if keyboardFocus, hot == nil, pinned == nil, !steps.isEmpty { hot = 0 }
            } else {
                keyboardFocus = false
                if pinned == nil { hot = nil }
            }
        }
        .onDisappear { keysTaken.wrappedValue = false }
    }

    private var steps: [Waterfall.Step] { chart.steps }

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
    private var tipBar: Int? { demo != nil ? demo?.pinnedBar : shown }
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
                Text(Waterfall.hours(tick))
                    .font(ReaderTheme.Size.chip)
                    .monospacedDigit()
                    .foregroundStyle(ReaderTheme.faint)
                    .frame(width: axisWidth - 10, alignment: .trailing)
                    .offset(x: -axisWidth, y: y(tick) - 7)
                    .accessibilityHidden(true)
            }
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
                guard pinned == nil else { return }
                let index = column(at: point.x, gap: gap)
                if hot != index { hot = index }
            case .ended:
                pointerInPlot = false
                if pinned == nil, !(focused && keyboardFocus) { hot = nil }
            }
        }
        // Today detail A: a click reads the bar in its own window rather than unfolding every
        // summary inside the card. A card Weeks pinned lets go, since the window says more.
        // Held, the bar dips, as a button does; let go anywhere but on it and nothing opens.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($pressed) { drag, held, _ in
                    held = pressedColumn(drag, width: width, gap: gap)
                }
                .onEnded { drag in
                    guard let index = pressedColumn(drag, width: width, gap: gap) else { return }
                    keyboardFocus = false
                    focused = true
                    pinned = nil
                    openDetail(index)
                }
        )
        .modifier(PointingHandCursor())
        .overlay(alignment: .topLeading) {
            if let index = tipBar, steps.indices.contains(index) {
                let step = steps[index]
                let flip = index >= steps.count - 2
                // A bar Weeks pinned wears the hover card, held still: the same lines, cut the
                // same way, with no ring or footer. The detail window is where the rest is read.
                ReaderMorphingTooltip(id: index, pinned: false) { tooltip(step) }
                    // #351, G1: the opened bar's tooltip is part of the day's stop, so the cut-out
                    // takes it in too rather than leaving it under the dim. One view throughout,
                    // so the anchor the tour measures never comes and goes under it.
                    .tourAnchor(tourOpens && index == chart.momentIndex ? .timeline : nil)
                    .onHover { pointerOnTip = $0 }
                    // Only a pinned card takes the pointer. Unpinned, the card's own hover area
                    // sat over the next column, below its bar: the plot heard the pointer leave
                    // there, so the card faded out and in between bars instead of gliding, and
                    // cleared when the pointer stopped under the next bar.
                    .allowsHitTesting(pinned != nil && !tourOpens)
                    .alignmentGuide(.leading) { flip ? $0.width : 0 }
                    .offset(
                        x: CGFloat(index) * gap + inset + (flip ? -12 : barWidth + 12),
                        y: max(0, min(y(step.to), plotHeight - 120))
                    )
                    .opacity(tipShows ? 1 : 0)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(by: -1) }
        .onKeyPress(.rightArrow) { move(by: 1) }
        .onKeyPress(.return) { openFromKeyboard() }
        .onKeyPress(.space) { openFromKeyboard() }
        // The same test as the Esc below, so the page knows when the key is spoken for.
        .onChange(of: pinned != nil || (focused && hot != nil), initial: true) { _, takes in
            escapeTaken.wrappedValue = takes
        }
        .onDisappear { escapeTaken.wrappedValue = false }
        // Esc, and a click outside the chart, close a pinned tooltip; the click also hands the
        // arrows back to the window, so ← → step days again.
        .background(PinnedTooltipDismissal(isActive: pinned != nil || focused) { escape in
            if escape {
                guard pinned != nil || hot != nil else { return false }
                pinned = nil
                hot = nil
                return true
            }
            if !(pointerInPlot || pointerOnTip) {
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
        guard let new else {
            withAnimation(Theme.Motion.crossfade) { tipVisible = false }
            return
        }
        if old == nil || !tipVisible {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { shown = new }
            withAnimation(Theme.Motion.crossfade) { tipVisible = true }
        } else {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select)) { shown = new }
        }
    }

    private func pin(_ index: Int) {
        hot = index
        pinned = index
    }

    /// E6: Weeks asked for a bar on this day. It opens once the bars have risen, so the card
    /// lands beside a bar that is already there.
    ///
    /// The request is cleared only after the pin. This task's id is the request, so clearing it
    /// first cancelled the task during its wait, and the day opened with nothing pinned.
    private func pinFromWeeks() async {
        guard let request = openBar.wrappedValue, request.day == dayKey else { return }
        guard let found = chart.bar(for: request.target) else {
            openBar.wrappedValue = nil
            return
        }
        // After the rise has run (it clears any pin), and after the bars have stood up.
        if reduceMotion { await Task.yield() } else { try? await Task.sleep(for: .milliseconds(420)) }
        guard !Task.isCancelled, openBar.wrappedValue == request else { return }
        pin(found.index)
        highlight = found.highlight
        openBar.wrappedValue = nil
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard let next = chart.bar(from: pinned ?? hot, by: offset) else { return .ignored }
        keyboardFocus = true
        if pinned != nil { pinned = next }
        hot = next
        return .handled
    }

    /// Return or Space on the chart: the bar under the keyboard, in the detail window.
    private func openFromKeyboard() -> KeyPress.Result {
        guard !steps.isEmpty else { return .ignored }
        keyboardFocus = true
        let index = pinned ?? hot ?? 0
        pinned = nil
        openDetail(index)
        return .handled
    }

    private func bar(_ step: Waterfall.Step, index: Int) -> some View {
        RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip)
            .fill(fill(step))
            .overlay {
                if step.kind == .meetings {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.line)
                }
            }
            // A slot that holds another app today crossfades to its colour.
            .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: dayKey)
            .scaleEffect(x: 1, y: height(index), anchor: .bottom)
            .animation(
                reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5)
                    .delay(Double(index) * 0.09),
                value: risen
            )
            .scaleEffect(Theme.Motion.pressScale(pressed == index, reduceMotion: reduceMotion), anchor: .bottom)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: pressed)
            .opacity(dims(index) ? 0.42 : 1)
            .overlay {
                if focused, keyboardFocus, opened == index {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.block).stroke(ReaderTheme.accent, lineWidth: 2).padding(-2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(step.name), \(Waterfall.duration(step.minutes))")
            .accessibilityValue(chart.sentence(for: step) ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openDetail(index) }
    }

    private func fill(_ step: Waterfall.Step) -> Color {
        switch step.kind {
        case .app: return Color(hex: step.colorHex ?? AppPalette.hex(forApp: step.name))
        case .others: return ReaderTheme.others
        case .meetings: return ReaderTheme.surface
        case .total: return ReaderTheme.totalBar
        }
    }

    private func tooltip(_ step: Waterfall.Step) -> some View {
        ReaderTooltip(
            title: step.name,
            value: Waterfall.duration(step.minutes),
            detail: chart.summary(for: step),
            rows: chart.rows(for: step),
            sentences: chart.sentence(for: step).map { [$0] } ?? [],
            // I2: two or three of the app's summaries, in the order you did them.
            moments: chart.moments(for: step).map {
                (Format.clock($0.start, timeZone: .current, locale: .autoupdatingCurrent), $0.text)
            },
            highlightedRow: step.kind == .others ? highlight : nil,
            showsWholeDetail: tourOpens,
            // The card around it is the morphing one, which crossfades this content between bars.
            chrome: false
        )
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 1) {
                    Text(step.name)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.text)
                        .lineLimit(2)
                    Text(Waterfall.duration(step.minutes))
                        .font(ReaderTheme.Size.small)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.muted)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .opacity(dims(index) ? 0.5 : 1)
                .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: dayKey)
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: opened)
    }

    /// Bars start flat and rise, one after another, when the chart first appears.
    private func rise() async {
        hot = nil
        pinned = nil
        guard !reduceMotion else {
            risen = true
            return
        }
        risen = false
        try? await Task.sleep(for: .milliseconds(30))
        risen = true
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
        view.update(isActive: isActive, dismiss: dismiss)
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.update(isActive: isActive, dismiss: dismiss)
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.update(isActive: false, dismiss: nil) }

    final class MonitorView: NSView {
        private var dismiss: ((Bool) -> Bool)?
        private var monitor: Any?

        func update(isActive: Bool, dismiss: ((Bool) -> Bool)?) {
            self.dismiss = dismiss
            if isActive, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    if event.type == .keyDown {
                        guard event.keyCode == 53,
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
