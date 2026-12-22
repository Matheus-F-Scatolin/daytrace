import SwiftUI
import WorklensCore

/// The reader: your days in the rail shell of the 2026-09 redesign — an icon rail on the left,
/// one page on the right.
///
/// It is not the window #95 deleted. That one was a chat client onto data the MCP server already
/// exposes, and Claude Desktop reads it better; this makes no model call of its own.
///
/// Since the core cut (2026-10-05) it has two places: Today, one day's waterfall, and Weeks, the
/// week's grid. Search, the timeline and the stats are Claude's to read over MCP.
struct ReaderView: View {
    @ObservedObject var model: AppModel
    /// D2: the title nudge, bumped by the pages' chevrons and by the arrow keys below.
    @State private var nudge = ReaderNudge()
    /// E7: the once-only arrow hint over Today, put away by the first arrow.
    @State private var arrowHint = false
    /// E2: the Today chart has the keyboard, so bare ← → are its, not the window's.
    @State private var chartHasKeys = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ReaderRail(model: model)
                .zIndex(1)
            // E1: one page at a time, keyed by where the rail is, so a rail click fades and
            // raises the page in while the rail's square slides to it.
            ZStack {
                // #286: Settings takes the page's place while the gear is lit; the rail stays.
                if let section = model.settingsSection {
                    SettingsPage(model: model, section: section)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(pageKey)
                        .transition(pageTransition(settings: true))
                } else {
                    VStack(spacing: 0) {
                        // #349: the invented week says so above both pages, with its way out.
                        if model.isShowingSampleWeek { SampleWeekRibbon(model: model) }
                        page
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // E7: a built page crossfades in over its skeleton.
                            .animation(
                                reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderLoading.contentFade),
                                value: pagePhase
                            )
                    }
                    // UX 18, 19, 29: the month under the date, the ⌘F field, and two-finger swipes.
                    .modifier(ReaderPageOverlays(model: model) { step(by: $0) })
                    .id(pageKey)
                    .transition(pageTransition(settings: false))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // While the tour runs it cuts its stops out of the page: a page fading out under it
            // would leave two of each anchor for a moment, so the swap is a cut then.
            .animation(model.tour.state == nil ? Theme.Motion.entrance : nil, value: pageKey)
        }
        .background(ReaderTheme.canvas)
        .foregroundStyle(ReaderTheme.text)
        .frame(
            minWidth: Theme.ReaderWindow.minWidth,
            idealWidth: Theme.ReaderWindow.idealWidth,
            minHeight: Theme.ReaderWindow.minHeight,
            idealHeight: Theme.ReaderWindow.idealHeight
        )
        // E8: the title bar is hidden (`WorklensApp`), so the page's own serif title is the only
        // heading; the window's title still follows the page for the Window menu and Mission
        // Control.
        .navigationTitle(windowTitle)
        .background(windowShortcuts)
        .tourOverlay(model.tour)
        .updateOverlays(model.updateFlow)
        .task {
            // The reader tick refreshes the day list and the open document, and nothing else
            // knows this window exists: closing a `Window(id:)` leaves the model's selection
            // where it was, so the model is told when to stop.
            model.readerWindow(isVisible: true)
            await model.readerAppeared()
        }
        .onDisappear {
            model.readerWindow(isVisible: false)
            model.readerOverlay = nil
        }
        .onChange(of: pageKey) { _, _ in model.readerOverlay = nil }
    }

    // MARK: The page

    /// E8: `Today`, the day's date, `Week of 14 December 2026` or `Settings`: what the page is.
    private var windowTitle: String {
        if model.settingsSection != nil { return String(localized: "Settings", comment: "Rail item") }
        guard model.readerIndexLoaded, model.readerHasDays else { return ReaderCopy.windowTitle }
        switch model.readerPlace {
        case .today:
            guard case let .day(day)? = model.readerDocument?.selection ?? model.readerSelection else {
                return ReaderPlace.today.title
            }
            return day == DayBoundaries.dayString(Date())
                ? ReaderShellCopy.today
                : ReaderShellCopy.dayTitle(day, locale: .autoupdatingCurrent)
        case .weeks:
            guard let document = model.readerDocument, document.kind == .weekly else {
                return ReaderPlace.weeks.title
            }
            return document.calendar?.title ?? document.title
        }
    }

    /// The skeleton, or what replaced it.
    private var pagePhase: Int {
        if !model.readerIndexLoaded { return 0 }
        if model.readerPlace == .weeks, model.readerDocument?.kind != .weekly, model.readerLoading { return 1 }
        return 2
    }

    /// Which page is up: Settings (whichever section; Settings moves between its own), or a
    /// reading place, in your days or the sample week's.
    private var pageKey: String {
        if model.settingsSection != nil { return "settings" }
        return "\(model.isShowingSampleWeek ? "sample" : "yours").\(model.readerPlace.rawValue)"
    }

    /// E1: the page coming in fades and rises 6 pt (Settings, which opens beside the rail, comes
    /// in 12 pt from the right); the page going fades out in 0.12 s. Under Reduce Motion, a fade.
    private func pageTransition(settings: Bool) -> AnyTransition {
        // A transition carrying its own animation runs even when the swap has none, so during the
        // tour (see `body`) the page cuts: the outgoing page's anchors never linger under it.
        guard model.tour.state == nil else { return .identity }
        let arrive: AnyTransition = settings
            ? .offset(x: ReaderMotion.settingsSlide) : .offset(y: ReaderMotion.pageRise)
        return .asymmetric(
            insertion: Theme.Motion.transition(.opacity.combined(with: arrive), reduceMotion: reduceMotion)
                .animation(reduceMotion ? Theme.Motion.crossfade : Theme.Motion.entrance),
            removal: .opacity.animation(.easeOut(duration: ReaderMotion.pageOut))
        )
    }

    @ViewBuilder
    private var page: some View {
        if !model.readerIndexLoaded {
            // E7: the first open, and the sample week building: the page's own shape.
            ReaderSkeleton(place: model.readerPlace)
                .transition(.opacity)
        } else if !model.readerHasDays, model.waitingForFirstSummary {
            // G4, I7: after the welcome and before your first summary: a live waiting page that
            // gives way to the first bar, rather than an empty one.
            FirstSummaryWaitingPage(model: model)
        } else if !model.readerHasDays {
            // Nothing recorded yet: Today's own plain sentence, nothing invented to fill it, and
            // under it that the page fills in by itself, or the one thing in the way.
            ReaderMessage(
                symbol: "sun.max", title: ReaderShellCopy.todayNothing,
                detail: model.readerEmptyDetail(for: nil)
            )
        } else {
            switch model.readerPlace {
            case .today:
                TodayPage(model: model, nudge: $nudge, arrowHint: $arrowHint, chartHasKeys: $chartHasKeys)
            case .weeks:
                if let document = model.readerDocument, document.kind == .weekly {
                    WeekPage(model: model, document: document, nudge: $nudge)
                } else if model.readerLoading {
                    ReaderSkeleton(place: .weeks)
                        .transition(.opacity)
                } else {
                    ReaderMessage(
                        symbol: "calendar", title: model.readerSelection.map { ReaderShellCopy.nothing($0) } ?? ReaderShellCopy.weekNothing,
                        detail: model.readerEmptyDetail(for: model.readerSelection)
                    )
                }
            }
        }
    }

    /// Every key this window answers, hung on zero-opacity buttons because an `LSUIElement` app
    /// has no menu bar to hang one on.
    ///
    /// ⌘← and ⌘→ step through the days, or through the weeks on Weeks — the pair every other
    /// "previous / next" in macOS is bound to — and so do ← and → on their own, which is what a
    /// hand reaches for first. Settings, which has text fields, turns all four off.
    ///
    /// E2 changed one thing here, on purpose: while the waterfall has the keyboard (Tab reached
    /// it; a click never does), bare ← → move between its bars instead of stepping days, as in
    /// any chart you can focus. ⌘← ⌘→ still step days, and Esc or a click gives the bare arrows
    /// back.
    private var windowShortcuts: some View {
        Group {
            // #286: ⌘, from inside the window too, for when `DockPresence` has not put a menu
            // bar up yet. The top menu's "Settings…" carries the same key.
            Button(String(localized: "Settings…", comment: "Menu row")) { model.openSettingsFromKeyboard() }
                .keyboardShortcut(",", modifiers: .command)
            Button(ReaderShellCopy.previousDay) { step(by: 1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(pageKeysOff)
            Button(ReaderShellCopy.nextDay) { step(by: -1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(pageKeysOff)
            Button(ReaderShellCopy.previousDay) { step(by: 1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(pageKeysOff || chartHasKeys)
            Button(ReaderShellCopy.nextDay) { step(by: -1) }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(pageKeysOff || chartHasKeys)
            // E7: ⌘1 and ⌘2, the rail's Today and Weeks. Like the rail, they leave Settings too.
            Button(ReaderPlace.today.title) { model.openFromRail(.today) }
                .keyboardShortcut("1", modifiers: .command)
            Button(ReaderPlace.weeks.title) { model.openFromRail(.weeks) }
                .keyboardShortcut("2", modifiers: .command)
            // E3: T, back to today (on Weeks, to this week). Off in Settings, which has text
            // fields, and while the tour is walking you through the pages.
            Button(ReaderShellCopy.backToToday) { model.showTodayFromKeyboard() }
                .keyboardShortcut("t", modifiers: [])
                .disabled(pageKeysOff || model.tour.state != nil)
            // UX 19: ⌘F opens the find field over the page, and puts it away again.
            Button(FindCopy.placeholder) { model.toggleReaderOverlay(.find) }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(model.settingsSection != nil)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Settings has text fields of its own; the open month and the find field take the keys.
    private var pageKeysOff: Bool { model.settingsSection != nil || model.readerOverlay != nil }

    private func step(by offset: Int) {
        // E7: the first arrow is the hint understood.
        if arrowHint {
            withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderArrowHint.fadeOut)) {
                arrowHint = false
            }
        }
        // D2: at the newest or oldest day or week the title nudges, rather than nothing happening.
        // With nothing selected yet a step lands on the newest day, so that is not an end.
        if model.readerSelection != nil, !model.canStepReader(by: offset) { nudge.bump(step: offset) }
        if model.readerPlace == .weeks { model.stepWeek(by: offset) } else { model.stepReader(by: offset) }
    }
}

/// A centred sentence: an empty page.
struct ReaderMessage: View {
    let symbol: String
    let title: String
    let detail: String?

    var body: some View {
        VStack(spacing: Theme.Space.row) {
            Image(systemName: symbol)
                .font(ReaderTheme.Size.emptyGlyph)
                .foregroundStyle(ReaderTheme.faint)
            Text(title)
                .font(ReaderTheme.serif(20))
                .foregroundStyle(ReaderTheme.text)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(ReaderTheme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: Theme.ReaderWindow.cardWidth)
            }
        }
        .padding(Theme.Space.pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// An empty Today or Weeks inside its page: the plain sentence, and under it that the page fills
/// in by itself or what is in the way, when the page is still now.
struct EmptyPageLines: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .foregroundStyle(ReaderTheme.muted)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(ReaderTheme.muted)
                    .frame(maxWidth: Theme.ReaderWindow.cardWidth)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}
