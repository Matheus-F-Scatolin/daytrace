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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                if let chart = model.readerDocument?.waterfall {
                    VStack(spacing: 12) {
                        facts(chart)
                        WaterfallChart(chart: chart, dayKey: dayKey)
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
                } else if model.readerLoading {
                    // E7: the page's own shape while it builds, not a spinner.
                    ReaderSkeleton(place: .today, showsTitle: false)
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
            // E7: the built page crossfades in over its skeleton.
            .animation(.easeOut(duration: ReaderLoading.contentFade), value: contentPhase)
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
        .task(id: hasChart) { await offerArrowHint() }
    }

    private var hasChart: Bool { model.readerDocument?.waterfall != nil }

    /// Which of its three states the page is in, so a change between them crossfades.
    private var contentPhase: Int {
        hasChart ? 0 : model.readerLoading ? 1 : 2
    }

    /// The first time a day's chart is up, the arrow hint fades in, stays three seconds and
    /// fades out. It is claimed at once, so it never comes back, whatever happens next.
    private func offerArrowHint() async {
        guard hasChart, model.readerClaimsArrowHint() else { return }
        try? await Task.sleep(for: .seconds(ReaderArrowHint.delay))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: ReaderArrowHint.fadeIn)) { arrowHint.wrappedValue = true }
        try? await Task.sleep(for: .seconds(ReaderArrowHint.visible))
        withAnimation(.easeOut(duration: ReaderArrowHint.fadeOut)) { arrowHint.wrappedValue = false }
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

    private var header: some View {
        VStack(spacing: 2) {
            todayLine
            dateLine
        }
    }

    /// E3: `Today` or `Yesterday` above the date, and Back to today on any other day. Always
    /// its own height, so the capsule popping in never moves the date under it.
    private var todayLine: some View {
        let offersBack = model.readerOffersBackToToday(from: day)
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
                BackToTodayButton { model.showToday() }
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
struct WaterfallChart: View {
    let chart: Waterfall
    /// Changes when the day does: the bars spring to the new day's heights (E1).
    let dayKey: String

    @State private var hot: Int?
    @State private var risen = false
    /// #357: on the tour's "One bar, opened up" stop the first bar's tooltip is pinned open,
    /// so the stop shows what it says without anybody having to find the bar with the pointer.
    @ObservedObject private var tour = AppModel.shared.tour
    @FocusState private var focused: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .onChange(of: dayKey) { _, _ in hot = nil }
        .onChange(of: focused) { _, value in hot = value }
    }

    private var steps: [Waterfall.Step] { chart.steps }

    /// The bar whose tooltip is open: `momentIndex` while the tour is on its stop, else the one
    /// under the pointer or the keyboard focus.
    private var opened: Int? {
        tour.state?.stop == .moment ? chart.momentIndex : hot
    }
    private var scale: CGFloat { CGFloat(chart.scaleMinutes) }

    private func y(_ minutes: Int) -> CGFloat { plotHeight - CGFloat(minutes) / scale * plotHeight }

    private func plot(width: CGFloat) -> some View {
        let gap = width / CGFloat(steps.count)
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
                    .opacity(risen ? 1 : 0)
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
        .overlay(alignment: .topLeading) {
            if let hot = opened, steps.indices.contains(hot) {
                let step = steps[hot]
                let flip = hot >= steps.count - 2
                tooltip(step)
                    // #351: the opened bar's tooltip is part of the moment stop, so the cut-out
                    // takes it in too rather than leaving it under the dim.
                    .tourAnchor(hot == chart.momentIndex ? .moment : nil)
                    .alignmentGuide(.leading) { flip ? $0.width : 0 }
                    .offset(
                        x: CGFloat(hot) * gap + inset + (flip ? -12 : barWidth + 12),
                        y: max(0, min(y(step.to), plotHeight - 120))
                    )
            }
        }
    }

    private func bar(_ step: Waterfall.Step, index: Int) -> some View {
        let isHot = opened == index
        return RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip)
            .fill(fill(step))
            .overlay {
                if step.kind == .meetings {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip).strokeBorder(ReaderTheme.line)
                }
            }
            // A slot that holds another app today crossfades to its colour.
            .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: dayKey)
            .brightness(isHot && step.kind != .meetings ? 0.04 : 0)
            .scaleEffect(x: 1, y: risen ? 1 : 0, anchor: .bottom)
            .animation(
                reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5)
                    .delay(Double(index) * 0.09),
                value: risen
            )
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hot = index } else if hot == index { hot = nil }
            }
            .focusable()
            .focused($focused, equals: index)
            .focusEffectDisabled()
            .overlay {
                if focused == index {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.block).stroke(ReaderTheme.accent, lineWidth: 2).padding(-2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(step.name), \(Waterfall.duration(step.minutes))")
            .accessibilityValue(chart.sentence(for: step) ?? "")
            .tourAnchor(index == chart.momentIndex ? .moment : nil)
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
            sentences: chart.sentence(for: step).map { [$0] } ?? []
        )
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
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
                .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: ReaderMotion.barColourFade), value: dayKey)
    }

    /// Bars start flat and rise, one after another, when the chart first appears.
    private func rise() async {
        hot = nil
        guard !reduceMotion else {
            risen = true
            return
        }
        risen = false
        try? await Task.sleep(for: .milliseconds(30))
        risen = true
    }
}

/// E3: the capsule that takes you back to today from any other day.
private struct BackToTodayButton: View {
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(ReaderShellCopy.backToToday)
                Image(systemName: "chevron.right")
                    .font(ReaderTheme.Size.axis.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(ReaderTheme.Size.chip.weight(.medium))
            .foregroundStyle(ReaderTheme.text)
            .padding(.leading, 10)
            .padding(.trailing, 9)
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
        .help("\(ReaderShellCopy.backToToday)  T")
    }
}
