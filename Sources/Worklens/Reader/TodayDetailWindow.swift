import AppKit
import SwiftUI
import WorklensCore

/// Today detail A: one Today bar read in full, in a window of its own. A click on a bar opens it
/// (`AppModel.openTodayDetail`); the tooltip stays a glance, and this is where every moment is.
///
/// The app's name and time, a strip of the day with the stretches you were in it, then every
/// moment, scrolling. Pointing at a moment marks it on the strip, and pointing at the strip lights
/// the moment nearest the pointer; a click there scrolls to it (UX 22). On Others and Total each
/// app keeps its own colour, named in a legend that dims or keeps one of them (UX 23). A row under
/// the pointer shows its project, which a click changes (UX 25).
///
/// ‹ › and the ← → keys go to the bar before or after, round the ends, and only the words and the
/// stretches change: the buttons, the strip and the frame stay where they are (UX 21). Done, Esc
/// or the close button close it. The window follows its day as it is read again (UX 2, UX 20).
struct TodayDetailWindow: View {
    @ObservedObject var model: AppModel

    /// The moment under the pointer, on the list or by way of the strip.
    @State private var pointed: String?
    /// Where the strip's marker stands. It stays put while the marker fades out.
    @State private var needle: Date?
    @State private var needleShown = false
    /// The marker glides between moments, but appears where you point.
    @State private var needleGlides = false

    /// The legend entry under the pointer, and the one a click kept.
    @State private var hoveredApp: String?
    @State private var keptApp: String?
    /// An app picked from `N more`, which has a place in the line from then on.
    @State private var pickedApp: String?

    /// The moment a click on Weeks landed on, washed for a moment (UX 26).
    @State private var landed: String?
    /// Where the pointer was as the window opened on that moment: it does not count until it moves.
    @State private var restingPointer: NSPoint?

    /// The day's project spans, and the names just picked, until the spans are read again.
    @State private var spans: [ProjectSpan]?
    @State private var refiled: [String: MomentProjects.Project?] = [:]
    @State private var visits = 0
    /// The row whose project menu is open.
    @State private var choosing: String?
    /// The row whose project has the keyboard: Return opens its menu then, rather than Done.
    @State private var focusedProject: String?

    /// What was last open, so the window does not flash empty as it closes.
    @State private var last: WaterfallDetailRequest?

    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the row a click on Weeks landed on stays washed, and how long the wash takes to go.
    private static let landedHold = 1.2
    private static let landedFade = 0.45
    /// A hand resting on the mouse moves it less than this.
    private static let pointerSlack = 4.0

    var body: some View {
        Group {
            if let request = model.todayDetail ?? last, let detail = request.detail {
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
        .overlay(alignment: .bottom) {
            SettingsToastView(toast: model.todayDetailToast, announce: model.settingsAnnounce)
                .padding(.bottom, Self.footerHeight - 8)
        }
        .background(ReaderTheme.canvas)
        .navigationTitle(title)
        // Esc closes it, as Done does.
        .background {
            Button("", action: close)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        // With an app kept, Esc brings the others back first.
        .background {
            ReaderEscape(isActive: keptApp != nil) {
                guard keptApp != nil, !SettingsFloatingMenu.isOpen else { return false }
                keep(nil)
                return true
            }
        }
        .onChange(of: model.todayDetail, initial: true) { _, request in
            if let request { last = request }
        }
        .onChange(of: windowState) { _, state in
            if state == .key { visits += 1 }
        }
        // The bar or the day it was on is gone: there is nothing left to read here.
        .onChange(of: model.todayDetail == nil) { _, closed in
            if closed { close() }
        }
        // Today's soft band goes with the window, whichever way it closed: Esc, Done, its button or
        // ⌘W. The window's own notice, since a closed window keeps its views and `onDisappear`
        // never comes.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notice in
            guard (notice.object as? NSWindow)?.identifier?.rawValue == AppModel.todayDetailWindowID else { return }
            model.todayDetail = nil
            // Once it is off the screen, so the next bar does not fade in from this one.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.3))
                if model.todayDetail == nil { last = nil }
            }
        }
    }

    private var title: String {
        guard let request = model.todayDetail ?? last, let step = request.detail?.step else {
            return ReaderCopy.detailWindowTitle
        }
        return ReaderCopy.detailTitle(step.name, day: request.day)
    }

    private func close() { dismissWindow(id: AppModel.todayDetailWindowID) }

    // MARK: The page

    private static let footerHeight: CGFloat = 52

    /// One bar of one day. A step to another is another page; the day read again is the same one.
    private struct Page: Hashable {
        var day: String
        var step: String
    }

    /// What a page opens on.
    private struct Opening: Equatable {
        var page: Page
        var landing: WaterfallFocus.Stretch?
        var keptApp: String?
        var count: Int
    }

    /// When the day's projects are read: the day, its chart, each move, and
    /// each return to the window, since Settings can undo a move or rename a project meanwhile.
    private struct Filing: Equatable {
        var day: String
        var chart: Waterfall
        var generation: Int
        var visits: Int
    }

    private func content(_ request: WaterfallDetailRequest, _ detail: WaterfallDetail) -> some View {
        let page = Page(day: request.day, step: detail.step.id)
        let shown = detail.moments.filter { keptApp == nil || $0.key == keptApp }
        return ScrollViewReader { scroller in
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    header(detail, page: page)
                    Text(
                        detail.subtitle(
                            in: request.chart, key: keptApp, timeZone: .current, locale: .autoupdatingCurrent) ?? " "
                    )
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .id(page)
                        .transition(.opacity)
                        .padding(.top, 4)
                        .padding(.horizontal, Self.margin)
                    // Its room is kept on a bar that is one app too, so the strip never moves (UX 21).
                    // The Meetings bar, which has no legend, says there what it counts.
                    ZStack(alignment: .leading) {
                        if !detail.legend.isEmpty {
                            DetailLegend(
                                entries: detail.legend, colorOf: { color(forKey: $0, in: request) },
                                kept: keptApp, picked: pickedApp, hovered: $hoveredApp,
                                keep: { keep($0) }, pick: { pickedApp = $0; if keptApp != $0 { keep($0) } }
                            )
                            .id(page)
                            .transition(.opacity)
                        } else if let note = detail.note {
                            Text(note)
                                .font(ReaderTheme.Size.rowDetail)
                                .foregroundStyle(ReaderTheme.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .padding(.horizontal, DetailLegend.itemPadding)
                                .id(page)
                                .transition(.opacity)
                        }
                    }
                    .frame(height: DetailLegend.height)
                    .padding(.top, 8)
                    .padding(.horizontal, Self.margin - DetailLegend.itemPadding)
                    if let strip = DayStrip(chart: request.chart, timeZone: .current) {
                        stripView(strip, request, detail, page: page, scroller: scroller)
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 10)
                SettingsHairline()
                FoundMomentScroll(request: request, detail: detail) {
                    ZStack {
                        moments(shown, request, detail)
                            .id(page)
                            .transition(.opacity)
                    }
                }
                .frame(maxHeight: .infinity)
                footer(request)
            }
            // A step to another bar crossfades what it changes, the list back at its top.
            .animation(Theme.Motion.crossfade, value: page)
            .onChange(of: Opening(page: page, landing: request.landing, keptApp: request.keptApp, count: request.opening), initial: true) {
                open(request, detail, scroller: scroller)
            }
            // The day read again can leave out what you were pointing at or had kept.
            .onChange(of: request.chart) {
                if let pointed, !detail.moments.contains(where: { $0.id == pointed }) {
                    self.pointed = nil
                    needleShown = false
                }
                let apps = detail.legend.map(\.key)
                if let keptApp, !apps.contains(keptApp) { keep(nil) }
                if let hoveredApp, !apps.contains(hoveredApp) { self.hoveredApp = nil }
            }
        }
        .task(id: Filing(day: request.day, chart: request.chart, generation: model.todayDetailFiling, visits: visits)) {
            let read = await model.momentSpans(day: request.day)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.crossfade) {
                spans = read
                refiled = [:]
            }
        }
    }

    private static let margin: CGFloat = 26

    /// A page starts with nothing pointed at, kept or washed, except what a click on Weeks asked for.
    private func open(_ request: WaterfallDetailRequest, _ detail: WaterfallDetail, scroller: ScrollViewProxy) {
        pointed = nil
        needleGlides = false
        needleShown = false
        hoveredApp = nil
        choosing = nil
        focusedProject = nil
        landed = nil
        restingPointer = nil
        let app = request.keptKey(in: detail)
        keptApp = app
        pickedApp = app
        // `FoundMomentScroll` scrolls to a moment ⌘F found, and washes it.
        if request.landing != nil || request.found != nil { restingPointer = NSEvent.mouseLocation }
        if let marked = request.marked(in: detail) {
            needle = marked.start
            needleShown = true
        }
        guard let moment = request.landed(in: detail) else { return }
        landed = moment.id
        Task { @MainActor in
            // Twice: the list measures its rows as it draws them, so the first pass can land short.
            for wait in [0.0, 0.05] {
                try? await Task.sleep(for: .seconds(wait))
                guard landed == moment.id else { return }
                scroller.scrollTo(moment.id, anchor: .center)
            }
            try? await Task.sleep(for: .seconds(Self.landedHold))
            if landed == moment.id { landed = nil }
        }
    }

    // MARK: Pointing

    /// Whether the pointer counts: not while it only rests where the window opened under it.
    private func pointerMoved() -> Bool {
        guard let resting = restingPointer else { return true }
        let now = NSEvent.mouseLocation
        guard hypot(now.x - resting.x, now.y - resting.y) > Self.pointerSlack else { return false }
        restingPointer = nil
        return true
    }

    private func point(_ moment: WaterfallDetail.Moment) {
        guard pointerMoved(), pointed != moment.id else { return }
        needleGlides = needleShown
        needle = moment.start
        needleShown = true
        pointed = moment.id
        landed = nil
    }

    private func leave(_ id: String? = nil) {
        guard pointerMoved(), id == nil || pointed == id else { return }
        pointed = nil
        needleShown = false
    }

    /// Keeps one app of Others or Total, folding the other rows away; the same one again, or nil,
    /// brings them back.
    private func keep(_ key: String?) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            keptApp = keptApp == key ? nil : key
            if keptApp == nil { hoveredApp = nil }
        }
    }

    // MARK: Parts

    private func header(_ detail: WaterfallDetail, page: Page) -> some View {
        let kept = keptApp.flatMap { key in detail.legend.first { $0.key == key } }
        let minutes = kept?.minutes ?? detail.step.minutes
        return HStack(alignment: .center, spacing: 0) {
            ZStack(alignment: .leading) {
                HStack(alignment: .center, spacing: 10) {
                    ReaderFill(color: barColor(detail.step), radius: ReaderTheme.Radius.swatch + 1)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(detail.step.name)
                        .font(ReaderTheme.Size.detailTitle)
                        .foregroundStyle(ReaderTheme.text)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                .id(page)
                .transition(.opacity)
            }
            Spacer(minLength: 12)
            Text(Waterfall.duration(minutes))
                .font(ReaderTheme.Size.detailFigure)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.text)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: minutes)
        }
        .padding(.horizontal, Self.margin)
        .accessibilityElement(children: .combine)
    }

    private func stripView(
        _ strip: DayStrip, _ request: WaterfallDetailRequest, _ detail: WaterfallDetail, page: Page,
        scroller: ScrollViewProxy
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailStrip(
                strip: strip,
                segments: detail.segments.map { segment in
                    let color = detail.tagsApps ? color(forKey: segment.key, in: request) : barColor(detail.step)
                    return (segment, color)
                },
                page: page,
                lit: hoveredApp ?? keptApp,
                needle: needle,
                needleShown: needleShown,
                needleGlides: needleGlides,
                focus: request.markedFocus,
                hovered: { date in
                    guard let date, let moment = detail.nearest(to: date, key: keptApp) else { return leave() }
                    point(moment)
                },
                clicked: { date in
                    guard let moment = detail.nearest(to: date, key: keptApp) else { return }
                    withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                        scroller.scrollTo(moment.id, anchor: .center)
                    }
                }
            )
            Text(underStrip(request, detail))
                .font(ReaderTheme.Size.small)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.muted)
                .contentTransition(.opacity)
                .animation(Theme.Motion.crossfade, value: pointed)
                .padding(.top, 8)
        }
        .padding(.top, 12)
        .padding(.horizontal, Self.margin)
    }

    /// The time of the moment pointed at. With none, which stretch is outlined, when one is; else
    /// nothing, with its line kept so the list below does not move.
    private func underStrip(_ request: WaterfallDetailRequest, _ detail: WaterfallDetail) -> String {
        if let pointed, let moment = detail.moments.first(where: { $0.id == pointed }) { return clock(moment.start) }
        guard request.markedFocus != nil,
              let range = request.chart.focusRange(timeZone: .current, locale: .autoupdatingCurrent)
        else { return " " }
        return ReaderShellCopy.focusMarked(range)
    }

    private func moments(
        _ shown: [WaterfallDetail.Moment], _ request: WaterfallDetailRequest, _ detail: WaterfallDetail
    ) -> some View {
        // One for the whole list: this runs again each time the pointer reaches another moment.
        let clocks = Format.clockFormatter(timeZone: .current, locale: .autoupdatingCurrent)
        let timeWidth = Self.timeWidth(detail.moments.map { clocks.string(from: $0.start) })
        let files = detail.step.kind != .meetings && detail.step.kind != .waiting && model.canFileMoments
        let filed = MomentProjects(moments: files ? detail.moments : [], spans: spans ?? [])
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if shown.isEmpty {
                    Text(detail.emptyLine)
                        .font(ReaderTheme.Size.control)
                        .foregroundStyle(ReaderTheme.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                }
                ForEach(shown) { moment in
                    let project = refiled[moment.id] ?? filed.byMoment[moment.id]
                    // Nothing is known about waiting time yet, so there is nothing to file.
                    let files = files && moment.key != WaterfallDetail.waitingKey
                    MomentRow(
                        time: clocks.string(from: moment.start),
                        timeWidth: timeWidth,
                        app: detail.tagsApps ? moment.app : nil,
                        swatch: color(forKey: moment.key, in: request),
                        text: moment.text,
                        lit: pointed == moment.id || choosing == moment.id,
                        landed: landed == moment.id,
                        filesProjects: files,
                        project: files && spans != nil ? project?.name ?? MomentProjectCopy.none : nil,
                        choosing: choosing == moment.id,
                        landedFade: Self.landedFade,
                        focusChanged: { on in
                            if on { focusedProject = moment.id } else if focusedProject == moment.id { focusedProject = nil }
                        },
                        choose: { anchor, byKeyboard in
                            choose(moment, now: project, anchor: anchor, byKeyboard: byKeyboard)
                        }
                    )
                    .opacity((hoveredApp ?? keptApp).map { $0 == moment.key } ?? true ? 1 : 0.42)
                    .animation(
                        Theme.Motion.wash(entering: hoveredApp != nil, reduceMotion: reduceMotion), value: hoveredApp)
                    .foundMomentWash(moment.id)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active: point(moment)
                        case .ended: leave(moment.id)
                        }
                    }
                    .id(moment.id)
                    .transition(.asymmetric(
                        insertion: Theme.Motion.transition(
                            .opacity.combined(with: .offset(y: 6)), reduceMotion: reduceMotion),
                        removal: .opacity.animation(Theme.Motion.crossfade)
                    ))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 12)
            // Rows arrive, leave and close up as the day is read again.
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: shown.map(\.id))
        }
    }

    /// The menu of projects, from the row's own word. The word changes as you pick, before the
    /// day's projects are read again.
    private func choose(
        _ moment: WaterfallDetail.Moment, now: MomentProjects.Project?, anchor: NSView, byKeyboard: Bool
    ) {
        guard let menu = model.momentProjectMenu() else { return }
        let chosen = menu.chosen(now)
        SettingsFloatingMenu.open(
            from: anchor, label: MomentProjectCopy.label(now?.name ?? MomentProjectCopy.none),
            rows: menu.choices.map {
                SettingsFloatingMenu.Row(
                    title: $0.name, aside: nil, heading: $0.heading, divided: $0.isNone && menu.choices.count > 1)
            },
            samples: [], chosen: chosen, byKeyboard: byKeyboard,
            onPick: { index in
                guard index != chosen else { return }
                let choice = menu.choices[index]
                guard model.moveMoment(moment, to: choice, outOf: now?.name) else { return }
                withAnimation(Theme.Motion.crossfade) {
                    refiled[moment.id] = .some(choice.isNone ? nil : .init(key: choice.spanKey, name: choice.name))
                }
            },
            onClose: { choosing = nil }
        )
        // After opening: opening it closes the one before, which clears this.
        if SettingsFloatingMenu.isOpen { choosing = moment.id }
    }

    /// ‹ and › side by side where they never move, then the name of the bar after this one.
    private func footer(_ request: WaterfallDetailRequest) -> some View {
        let previous = request.neighbourName(-1) ?? ""
        let next = request.neighbourName(1) ?? ""
        return HStack(spacing: 4) {
            DetailStepButton(systemName: "chevron.left") { model.stepTodayDetail(by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel(ReaderCopy.detailPrevious(previous))
                .help("\(ReaderCopy.detailPrevious(previous))  \u{2190}")
            DetailStepButton(systemName: "chevron.right") { model.stepTodayDetail(by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel(ReaderCopy.detailNext(next))
                .help("\(ReaderCopy.detailNext(next))  \u{2192}")
            ZStack(alignment: .leading) {
                Text(next)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    .lineLimit(1)
                    .id(next)
                    .transition(.opacity)
            }
            .animation(Theme.Motion.crossfade, value: next)
            .padding(.leading, 2)
            // The › button says it already.
            .accessibilityHidden(true)
            Spacer(minLength: 12)
            Button(String(localized: "Done", comment: "Button"), action: close)
                .buttonStyle(.settingsPrimary)
                .keyboardShortcut(focusedProject == nil ? .defaultAction : nil)
        }
        .padding(.horizontal, 14)
        .frame(height: Self.footerHeight)
        .overlay(alignment: .top) { SettingsHairline() }
    }

    // MARK: Values

    private func clock(_ date: Date) -> String {
        Format.clock(date, timeZone: .current, locale: .autoupdatingCurrent)
    }

    /// The time column fits its widest time: `09:10`, or `10:45 AM` on a 12-hour clock.
    private static func timeWidth(_ times: [String]) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let widest = Set(times).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(40, ceil(widest) + 2)
    }

    /// The bar's own colour, as the chart draws it.
    private func barColor(_ step: Waterfall.Step) -> Color {
        switch step.kind {
        case .app: return Color(hex: step.colorHex ?? AppPalette.hex(forApp: step.name))
        case .others: return ReaderTheme.others
        case .meetings: return ReaderTheme.faint
        case .waiting: return ReaderTheme.waiting
        case .total: return ReaderTheme.totalBar
        }
    }

    /// An app's own colour, on the bars that gather several (UX 23).
    private func color(forKey key: String, in request: WaterfallDetailRequest) -> Color {
        key == WaterfallDetail.waitingKey
            ? ReaderTheme.waiting : Color(hex: request.chart.colorHex(forKey: key))
    }
}

// MARK: - The legend

/// UX 23: the apps inside Others or Total, each with its colour and its time, on one line. As many
/// as fit, up to five, then `N more`, which lists the rest. Pointing at one dims the others on the
/// strip and in the list; a click keeps it.
private struct DetailLegend: View {
    let entries: [WaterfallDetail.LegendEntry]
    let colorOf: (String) -> Color
    let kept: String?
    let picked: String?
    @Binding var hovered: String?
    let keep: (String) -> Void
    let pick: (String) -> Void
    @State private var anchor = SettingsMenuAnchorBox()
    @State private var menuOpen = false

    static let itemPadding: CGFloat = 6
    private static let spacing: CGFloat = 6
    static let height: CGFloat = 21
    private static let most = 5

    var body: some View {
        GeometryReader { proxy in
            let shown = shown(in: proxy.size.width)
            let rest = entries.filter { entry in !shown.contains(entry) }
            HStack(spacing: Self.spacing) {
                ForEach(shown) { entry in
                    LegendButton(title: Self.title(entry), color: colorOf(entry.key), lit: kept == entry.key) {
                        keep(entry.key)
                    } hover: { inside in
                        if inside { hovered = entry.key } else if hovered == entry.key { hovered = nil }
                    }
                    .accessibilityHint(L10n.string("Shows only this app. Press again for all of them"))
                }
                if !rest.isEmpty {
                    LegendButton(title: ReaderShellCopy.more(rest.count), color: nil, lit: menuOpen) {
                        open(rest)
                    } hover: { _ in }
                    .background(SettingsMenuAnchor(box: anchor))
                }
            }
            .frame(height: Self.height)
        }
        .frame(height: Self.height)
    }

    private static func title(_ entry: WaterfallDetail.LegendEntry) -> String {
        entry.label + " " + Waterfall.duration(entry.minutes)
    }

    private static func width(_ title: String, swatch: Bool) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width) + itemPadding * 2 + (swatch ? 16 : 0) + 1
    }

    /// The most time first, as many as fit beside `N more`; the one picked from there always.
    private func shown(in width: CGFloat) -> [WaterfallDetail.LegendEntry] {
        var shown = Array(entries.prefix(Self.most))
        if let picked, !shown.contains(where: { $0.key == picked }), let entry = entries.first(where: { $0.key == picked }) {
            shown = shown.prefix(Self.most - 1) + [entry]
        }
        func needed() -> CGFloat {
            var widths = shown.map { Self.width(Self.title($0), swatch: true) }
            if shown.count < entries.count {
                widths.append(Self.width(ReaderShellCopy.more(entries.count - shown.count), swatch: false))
            }
            return widths.reduce(0, +) + Self.spacing * CGFloat(max(0, widths.count - 1))
        }
        while shown.count > 1, needed() > width {
            shown.remove(at: shown.last?.key == picked ? shown.count - 2 : shown.count - 1)
        }
        return shown
    }

    private func open(_ rest: [WaterfallDetail.LegendEntry]) {
        guard let view = anchor.view else { return }
        SettingsFloatingMenu.open(
            from: view, label: ReaderShellCopy.more(rest.count),
            rows: rest.map { .init(title: $0.label, aside: Waterfall.duration($0.minutes)) },
            samples: [], chosen: nil, byKeyboard: NSApp.currentEvent?.type == .keyDown,
            onPick: { pick(rest[$0].key) }, onClose: { menuOpen = false }
        )
        menuOpen = SettingsFloatingMenu.isOpen
    }
}

private struct LegendButton: View {
    let title: String
    /// Nil on `N more`, which stands for no one app.
    let color: Color?
    let lit: Bool
    let action: () -> Void
    let hover: (Bool) -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color {
                    ReaderFill(color: color, radius: ReaderTheme.Radius.swatch)
                        .frame(width: 10, height: 10)
                }
                Text(title)
                    .font(ReaderTheme.Size.rowDetail)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(hovered || lit ? ReaderTheme.text : ReaderTheme.muted)
            .padding(.horizontal, DetailLegend.itemPadding)
            .frame(height: 21)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(ReaderTheme.active)
                    .opacity(hovered || lit ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle())
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) {
                hovered = inside
                hover(inside)
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

// MARK: - The strip

/// The hour labels and the strip of the day under them: a stretch for each time you were in the
/// bar's app, and a marker where the moment you point at started.
private struct DetailStrip<Page: Hashable>: View {
    let strip: DayStrip
    let segments: [(segment: WaterfallDetail.Segment, color: Color)]
    let page: Page
    /// The app whose stretches stay full while the others step back; nil for all of them.
    let lit: String?
    let needle: Date?
    let needleShown: Bool
    let needleGlides: Bool
    /// The longest focus block, when a click on that fact opened this bar: the stretch holding it
    /// is outlined.
    let focus: FocusBlock?
    /// The time under the pointer, nil when it leaves; and the time clicked.
    let hovered: (Date?) -> Void
    let clicked: (Date) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { 20 }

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
                            // The first label starts at the strip's start, one at the strip's
                            // end ends there, and the ones between centre on their hour.
                            .alignmentGuide(.leading) { -(CGFloat(fraction) * (width - $0.width)) }
                            .transition(.opacity)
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
                        .frame(width: width, height: height)
                    stretches(width)
                        .id(page)
                        .transition(.opacity)
                    Capsule()
                        .fill(ReaderTheme.text)
                        .frame(width: 2, height: height + 10)
                        .offset(x: CGFloat(strip.fraction(needle ?? strip.start)) * width - 1, y: -5)
                        .animation(
                            needleGlides ? Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select) : nil,
                            value: needle)
                        .opacity(needleShown ? 1 : 0)
                        .animation(Theme.Motion.crossfade, value: needleShown)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(place): hovered(date(at: place.x, width: width))
                    case .ended: hovered(nil)
                    }
                }
                .onTapGesture { place in clicked(date(at: place.x, width: width)) }
                .modifier(PointingHandCursor())
            }
            .frame(height: height)
        }
        // The hours and the stretches settle as the day grows.
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: strip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func stretches(_ width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(segments, id: \.segment.id) { item in
                let from = CGFloat(strip.fraction(item.segment.start))
                let to = CGFloat(strip.fraction(item.segment.end))
                ReaderFill(color: item.color, radius: ReaderTheme.Radius.stretch)
                    .overlay {
                        if let focus, item.segment.start <= focus.start, item.segment.end >= focus.end {
                            RoundedRectangle(cornerRadius: ReaderTheme.Radius.stretch + 2)
                                .stroke(ReaderTheme.accent, lineWidth: 2)
                                .padding(-3)
                        }
                    }
                    .frame(width: max(2, (to - from) * width), height: height - 6)
                    .offset(x: from * width, y: 3)
                    .opacity(lit == nil || lit == item.segment.key ? 1 : 0.16)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.wash(entering: lit != nil, reduceMotion: reduceMotion), value: lit)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: segments.map(\.segment))
    }

    private func date(at x: CGFloat, width: CGFloat) -> Date {
        let fraction = width > 0 ? min(1, max(0, x / width)) : 0
        return strip.start.addingTimeInterval(strip.end.timeIntervalSince(strip.start) * fraction)
    }

    /// The stretches, read out: `09:10 to 10:10, 12:20 to 13:20`.
    private var spoken: String {
        let clocks = Format.clockFormatter(timeZone: .current, locale: .autoupdatingCurrent)
        return segments.map { item in
            L10n.format(
                "%1$@ to %2$@",
                clocks.string(from: item.segment.start), clocks.string(from: item.segment.end)
            )
        }
        .joined(separator: ", ")
    }
}

// MARK: - A row

/// One moment: the time it started, the app it was in on Others and Total, and the whole
/// summary. Lit while it is pointed at, with its project at its right edge.
private struct MomentRow: View {
    let time: String
    let timeWidth: CGFloat
    let app: String?
    let swatch: Color
    let text: String
    let lit: Bool
    /// The moment a click on Weeks landed on, whose wash lets go slowly.
    let landed: Bool
    /// Whether the row keeps room for a project, from before its name is read, so no line wraps
    /// again when it arrives. Not on Meetings or the sample week.
    let filesProjects: Bool
    let project: String?
    let choosing: Bool
    let landedFade: Double
    let focusChanged: (Bool) -> Void
    let choose: (_ anchor: NSView, _ byKeyboard: Bool) -> Void
    @State private var anchor = SettingsMenuAnchorBox()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the project takes at the right edge, kept free of the row's own words.
    private static let projectRoom: CGFloat = 118

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(time)
                .font(ReaderTheme.Size.small)
                .monospacedDigit()
                .foregroundStyle(ReaderTheme.muted)
                .lineLimit(1)
                .frame(width: timeWidth, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                if let app {
                    HStack(spacing: 6) {
                        ReaderFill(color: swatch, radius: ReaderTheme.Radius.bar)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(app).font(ReaderTheme.Size.small.weight(.semibold)).lineLimit(1)
                    }
                    .padding(.top, 2)
                    .padding(.trailing, filesProjects ? Self.projectRoom : 0)
                }
                Text(text)
                    .font(ReaderTheme.Size.moment)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.trailing, app == nil && filesProjects ? Self.projectRoom : 0)
            }
            .foregroundStyle(ReaderTheme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.row)
                .fill(ReaderTheme.surface)
                .opacity(lit || landed ? 1 : 0)
                .animation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: landedFade), value: landed)
                .animation(Theme.Motion.wash(entering: lit, reduceMotion: reduceMotion), value: lit)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .overlay(alignment: .topTrailing) {
            if let project {
                MomentProjectButton(name: project, open: choosing) {
                    guard let view = anchor.view else { return }
                    choose(view, NSApp.currentEvent?.type == .keyDown)
                }
                .background(SettingsMenuAnchor(box: anchor))
                .focused($focused)
                .onKeyPress(.return) {
                    guard let view = anchor.view else { return .ignored }
                    choose(view, true)
                    return .handled
                }
                .onChange(of: focused) { _, on in focusChanged(on) }
                .onDisappear { focusChanged(false) }
                .frame(maxWidth: Self.projectRoom, alignment: .trailing)
                .padding(.top, 6)
                .padding(.trailing, 6)
                // Drawn faintly rather than not at all, so Tab and VoiceOver still reach it.
                .opacity(lit || focused || choosing ? 1 : 0.001)
                .animation(Theme.Motion.wash(entering: lit, reduceMotion: reduceMotion), value: lit || focused || choosing)
            }
        }
    }
}

/// UX 25: the project a moment is filed under, in quiet words, which opens the menu to change it.
private struct MomentProjectButton: View {
    let name: String
    let open: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lit = hovered || open || focused
        Button(action: action) {
            ZStack(alignment: .trailing) {
                Text(name)
                    .font(ReaderTheme.Size.small)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .id(name)
                    .transition(.opacity)
            }
            .animation(Theme.Motion.crossfade, value: name)
            .foregroundStyle(lit ? ReaderTheme.text : ReaderTheme.muted)
            .padding(.horizontal, 6)
            .frame(height: 21)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(ReaderTheme.active)
                    .opacity(lit ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle())
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
        .accessibilityLabel(MomentProjectCopy.label(name))
        .accessibilityHint(MomentProjectCopy.chooseHint)
    }
}

/// ‹ or › at the window's foot: a fixed square that washes in the rail colour under the pointer,
/// so a second click lands on the same button whatever the names are.
private struct DetailStepButton: View {
    let systemName: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(ReaderTheme.Size.axis.weight(.semibold))
                .foregroundStyle(ReaderTheme.text)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                        .fill(ReaderTheme.rail)
                        .opacity(hovered ? 1 : 0)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ReaderPressStyle(scale: MotionToken.chevronPressScale))
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
    }
}
