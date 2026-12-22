import SwiftUI
import WorklensCore

/// Today detail A: one Today bar read in full, in a window of its own. A click on a bar opens it
/// (`AppModel.openTodayDetail`); the tooltip stays a glance, and this is where every moment is.
///
/// The app's name and time, a strip of the day with the stretches you were in it, then every
/// moment, scrolling. Pointing at a moment marks it on the strip. ‹ › and the ← → keys go to the
/// bar before or after, round the ends; Done, Esc or the close button close it.
struct TodayDetailWindow: View {
    @ObservedObject var model: AppModel
    /// The moment under the pointer, marked on the strip.
    @State private var pointed: Int?
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let request = model.todayDetail, let detail = request.detail {
                content(request, detail)
            } else {
                Text(ReaderCopy.detailNothingOpen)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(
            minWidth: Theme.DetailWindow.minWidth, maxWidth: .infinity,
            minHeight: Theme.DetailWindow.minHeight, maxHeight: .infinity
        )
        // A step to another bar crossfades the whole page, its list back at the top.
        .animation(Theme.Motion.crossfade, value: model.todayDetail?.index)
        .background(ReaderTheme.canvas)
        .navigationTitle(title)
        // Esc closes it, as Done does.
        .background {
            Button("", action: close)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: model.todayDetail) { _, _ in pointed = nil }
    }

    private var title: String {
        guard let request = model.todayDetail, let step = request.detail?.step else {
            return ReaderCopy.detailWindowTitle
        }
        return ReaderCopy.detailTitle(step.name, day: request.day)
    }

    private func close() { dismissWindow(id: AppModel.todayDetailWindowID) }

    private func content(_ request: WaterfallDetailRequest, _ detail: WaterfallDetail) -> some View {
        let strip = DayStrip(chart: request.chart, timeZone: .current)
        let marked = pointed.flatMap { id in detail.moments.first { $0.id == id } }
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header(detail)
                if let subtitle = detail.subtitle(timeZone: .current, locale: .autoupdatingCurrent) {
                    Text(subtitle)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .padding(.top, 4)
                }
                if let strip {
                    DetailStrip(
                        strip: strip,
                        segments: detail.segments.map { ($0, color(forKey: $0.key, in: request, detail: detail)) },
                        marked: marked?.start,
                        focus: request.markedFocus
                    )
                    .padding(.top, 18)
                    Text(marked.map { ReaderCopy.detailStripAt(clock($0.start)) } ?? restingHint(request))
                        .font(ReaderTheme.Size.small)
                        .foregroundStyle(ReaderTheme.muted)
                        .contentTransition(.opacity)
                        .animation(Theme.Motion.crossfade, value: marked?.id)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 20)
            .padding(.bottom, 10)
            SettingsHairline()
            FoundMomentScroll(request: request, detail: detail) { moments(request, detail) }
            footer(request)
        }
        .id(request.index)
        .transition(.opacity)
    }

    private func header(_ detail: WaterfallDetail) -> some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.swatch + 1)
                .fill(barColor(detail.step))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(detail.step.name)
                .font(ReaderTheme.Size.detailTitle)
                .foregroundStyle(ReaderTheme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Text(Waterfall.duration(detail.step.minutes))
                .font(ReaderTheme.Size.detailFigure)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.text)
        }
        .accessibilityElement(children: .combine)
    }

    private func moments(_ request: WaterfallDetailRequest, _ detail: WaterfallDetail) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if detail.moments.isEmpty {
                    Text(detail.emptyLine)
                        .font(ReaderTheme.Size.control)
                        .foregroundStyle(ReaderTheme.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                }
                ForEach(detail.moments) { moment in
                    MomentRow(
                        time: clock(moment.start),
                        app: detail.tagsApps ? moment.app : nil,
                        swatch: color(forKey: moment.key, in: request, detail: detail),
                        text: moment.text,
                        lit: pointed == moment.id
                    )
                    .foundMomentWash(moment.id)
                    .onHover { inside in
                        if inside {
                            pointed = moment.id
                        } else if pointed == moment.id {
                            pointed = nil
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    private func footer(_ request: WaterfallDetailRequest) -> some View {
        let previous = request.neighbourName(-1) ?? ""
        let next = request.neighbourName(1) ?? ""
        return HStack(spacing: 4) {
            DetailStepButton(title: previous, systemName: "chevron.left", leading: true) {
                model.stepTodayDetail(by: -1)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .accessibilityLabel(ReaderCopy.detailPrevious(previous))
            .help("\(ReaderCopy.detailPrevious(previous))  \u{2190}")
            DetailStepButton(title: next, systemName: "chevron.right", leading: false) {
                model.stepTodayDetail(by: 1)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .accessibilityLabel(ReaderCopy.detailNext(next))
            .help("\(ReaderCopy.detailNext(next))  \u{2192}")
            Spacer(minLength: 12)
            Button(String(localized: "Done", comment: "Button"), action: close)
                .buttonStyle(.settingsPrimary)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .overlay(alignment: .top) { SettingsHairline() }
    }

    /// Under the strip while no moment is pointed at: which stretch is outlined, when one is.
    private func restingHint(_ request: WaterfallDetailRequest) -> String {
        guard request.markedFocus != nil,
              let range = request.chart.focusRange(timeZone: .current, locale: .autoupdatingCurrent)
        else { return ReaderCopy.detailStripHint }
        return ReaderShellCopy.focusMarked(range)
    }

    private func clock(_ date: Date) -> String {
        Format.clock(date, timeZone: .current, locale: .autoupdatingCurrent)
    }

    /// The bar's own colour, as the chart draws it.
    private func barColor(_ step: Waterfall.Step) -> Color {
        switch step.kind {
        case .app: return Color(hex: step.colorHex ?? AppPalette.hex(forApp: step.name))
        case .others: return ReaderTheme.others
        case .meetings: return ReaderTheme.faint
        case .total: return ReaderTheme.totalBar
        }
    }

    /// A stretch on the strip and a moment's swatch: the bar's colour, except on Total, where
    /// each app keeps its own.
    private func color(forKey key: String, in request: WaterfallDetailRequest, detail: WaterfallDetail) -> Color {
        guard detail.step.kind == .total else { return barColor(detail.step) }
        return Color(hex: AppPalette.hex(forApp: request.chart.names[key] ?? key, key: key))
    }
}

/// The hour labels and the strip of the day under them: a stretch for each time you were in the
/// bar's app, and a marker where the moment under the pointer started.
private struct DetailStrip: View {
    let strip: DayStrip
    let segments: [(segment: WaterfallDetail.Segment, color: Color)]
    let marked: Date?
    /// The longest focus block, when a click on that fact opened this bar: the stretch holding it
    /// is outlined.
    let focus: FocusBlock?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(strip.marks, id: \.self) { mark in
                        let fraction = strip.fraction(mark)
                        Text(Format.clock(mark, timeZone: .current, locale: .autoupdatingCurrent))
                            .font(ReaderTheme.Size.axis)
                            .monospacedDigit()
                            .foregroundStyle(ReaderTheme.muted)
                            .fixedSize()
                            // The first label starts at the strip's start, the last ends at its
                            // end, and the ones between centre on their hour.
                            .alignmentGuide(.leading) { -(CGFloat(fraction) * (width - $0.width)) }
                    }
                }
                .frame(width: width, alignment: .topLeading)
            }
            .frame(height: 15)
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.strip)
                        .fill(ReaderTheme.rail)
                        .frame(width: width, height: Self.height)
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, item in
                        let from = CGFloat(strip.fraction(item.segment.start))
                        let to = CGFloat(strip.fraction(item.segment.end))
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.stretch)
                            .fill(item.color)
                            .overlay {
                                if let focus, item.segment.start <= focus.start, item.segment.end >= focus.end {
                                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.stretch + 2)
                                        .stroke(ReaderTheme.accent, lineWidth: 2)
                                        .padding(-3)
                                }
                            }
                            .frame(width: max(2, (to - from) * width), height: Self.height - 6)
                            .offset(x: from * width, y: 3)
                    }
                    Capsule()
                        .fill(ReaderTheme.text)
                        .frame(width: 2, height: Self.height + 10)
                        .offset(x: CGFloat(strip.fraction(marked ?? strip.start)) * width - 1, y: -5)
                        .opacity(marked == nil ? 0 : 1)
                        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: marked)
                        .animation(Theme.Motion.crossfade, value: marked == nil)
                }
            }
            .frame(height: Self.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The stretches, read out: `09:10 to 10:10, 12:20 to 13:20`.
    private var spoken: String {
        segments.map { item in
            L10n.format(
                "%1$@ to %2$@",
                Format.clock(item.segment.start, timeZone: .current, locale: .autoupdatingCurrent),
                Format.clock(item.segment.end, timeZone: .current, locale: .autoupdatingCurrent)
            )
        }
        .joined(separator: ", ")
    }
}

/// One moment: the time it started, the app it was in on Others and Total, and the whole
/// summary. Lit while the pointer is on it.
private struct MomentRow: View {
    let time: String
    let app: String?
    let swatch: Color
    let text: String
    let lit: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(time)
                .font(ReaderTheme.Size.small)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.muted)
                .frame(width: 40, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                if let app {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: ReaderTheme.Radius.bar)
                            .fill(swatch)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(app).font(ReaderTheme.Size.small.weight(.semibold))
                    }
                    .padding(.top, 2)
                }
                Text(text)
                    .font(ReaderTheme.Size.moment)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .foregroundStyle(ReaderTheme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.row)
                .fill(ReaderTheme.surface)
                .opacity(lit ? 1 : 0)
        )
        .contentShape(Rectangle())
        .animation(Theme.Motion.wash(entering: lit, reduceMotion: reduceMotion), value: lit)
        .accessibilityElement(children: .combine)
    }
}

/// ‹ Previous app and Next app › at the window's foot: plain words that wash in the rail colour
/// under the pointer.
private struct DetailStepButton: View {
    let title: String
    let systemName: String
    let leading: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if leading { chevron }
                Text(title).lineLimit(1)
                if !leading { chevron }
            }
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.text)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment).fill(ReaderTheme.rail).opacity(hovered ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle())
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
    }

    private var chevron: some View {
        Image(systemName: systemName)
            .font(ReaderTheme.Size.axis.weight(.semibold))
            .accessibilityHidden(true)
    }
}
