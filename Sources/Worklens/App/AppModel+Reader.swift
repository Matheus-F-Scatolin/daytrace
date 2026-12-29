import Foundation
import SwiftUI
import WorklensCore

/// How the reader *works*: every method behind the window that shows your days (#134, #138,
/// #233).
///
/// Split out of `AppModel.swift` because that file is 200 k and three consecutive waves of work
/// land here. What could not come along is the stored state — an extension holds no stored
/// properties — so `AppModel.swift` keeps the `@Published` declarations, the `readerSelection`
/// `didSet` that calls back into this file, and this file is the only thing that writes any of
/// them.
@MainActor
extension AppModel {
    /// True once anything at all has been recorded. The plain "nothing recorded" line is for the
    /// other case.
    var readerHasDays: Bool { !readerWeeks.isEmpty }

    /// The line under an empty page that is still now: that it fills in by itself, or what is in
    /// the way. `selection` nil is the reader with no days at all.
    func readerEmptyDetail(for selection: ReaderSelection?) -> String? {
        ReaderShellCopy.emptyDetail(
            selection: selection, setup: setupProgress, scheduler: state.scheduler
        )
    }

    /// E4: the line under Today's chart that counts the screenshots still waiting for a summary,
    /// and names what is in the way. Nil on the sample week, whose summaries never wait, and on
    /// a day with nothing waiting.
    func readerWaiting(for day: String?) -> ReaderWaiting? {
        guard let day, !isShowingSampleWeek, let entry = readerEntries[day],
              entry.pending > 0 || entry.onHold > 0 else { return nil }
        let overBudget: Bool = if case .budgetExceeded = state.scheduler { true } else { false }
        // Whether a way in the order still summarizes, decided as `refreshSummaryNotices` does:
        // a plan at its limit with nothing after it has stopped summarizing, not slowed it.
        let now = Date()
        let order = SummaryProviders.effective(config)
        let skips = summaryChain?.skipped() ?? []
        let signedOut = SummaryAlerts.signedOutTools(
            order: order, skips: skips, statuses: subscriptionStatuses, now: now)
        let summarizing = SummaryAlerts.summarizing(order: order, skips: skips, signedOut: signedOut, now: now)
        return ReaderWaiting.of(
            entry: entry,
            isToday: day == DayBoundaries.dayString(now),
            summariesSetUp: setupProgress.summaries,
            health: state.describeHealth,
            notices: state.notices,
            overBudget: overBudget,
            anythingSummarizes: summarizing != nil
        )
    }

    /// When the plan that stopped summaries opens again, nil when nothing stopped or nobody knows.
    private var summariesReturn: Date? {
        let now = Date()
        let order = SummaryProviders.effective(config)
        let skips = summaryChain?.skipped() ?? []
        let signedOut = SummaryAlerts.signedOutTools(
            order: order, skips: skips, statuses: subscriptionStatuses, now: now)
        return SummaryNotices.stopped(order: order, skips: skips, signedOut: signedOut, now: now)?.until
    }

    /// A step's page is still being built: the page on screen is the one being left, and is
    /// drawn faded so the click is seen to have landed.
    var readerIsTurning: Bool {
        readerLoading && readerDocument != nil && readerDocument?.selection != readerSelection
    }

    /// The menu's "Open Daytrace".
    func openReader(_ selection: ReaderSelection? = nil) {
        // #286: Settings shares this window now; a day asked for is a reading page.
        closeSettings()
        openWindow(id: AppModel.readerWindowID)
        Task { [weak self] in
            await self?.refreshReaderIndex()
            guard let self else { return }
            if let selection {
                self.select(selection)
            } else if self.readerSelection == nil {
                self.landReader()
            }
        }
    }

    /// Today detail A: a click on a Today bar opens its own window, with every moment of that
    /// app in full. The window is one instance: a second click turns it to the new bar and
    /// fronts it.
    ///
    /// `marksFocus`: opened from the longest focus block, which is marked on the strip.
    /// `landing` and `keptApp`: opened from the bar a click on Weeks pinned, so the window opens
    /// on that moment (UX 26) and, inside Others, on that app (UX 23). `found`: opened from ⌘F, on that moment (UX 19).
    func openTodayDetail(
        day: String, chart: Waterfall, index: Int, marksFocus: Bool = false,
        landing: WaterfallFocus.Stretch? = nil, keptApp: String? = nil, found: FoundMoment? = nil
    ) {
        guard chart.steps.indices.contains(index) else { return }
        todayDetailToast = nil
        var request = WaterfallDetailRequest(
            day: day, chart: chart, index: index, focusIndex: marksFocus ? index : nil,
            landing: landing, keptApp: keptApp, found: found)
        if todayDetail == nil || landing != nil || found != nil { todayDetailOpenings += 1 }
        request.opening = todayDetailOpenings
        request.found?.opening = todayDetailOpenings
        todayDetail = request
        openWindow(id: AppModel.todayDetailWindowID)
    }

    /// UX 20: the day the detail window is on was read again, so the window reads the new chart,
    /// on the same app. It closes when that app has nothing left on the day.
    func refreshTodayDetail(from document: ReaderDocument?) {
        guard let open = todayDetail, let document, document.selection == .day(open.day) else { return }
        guard let chart = document.waterfall else {
            todayDetail = nil
            return
        }
        if chart != open.chart { todayDetail = open.refreshed(with: chart) }
    }

    /// UX 20: the tick's read for a detail window on today while the reader is on another page or
    /// closed, so the window does not wait for you to go back to Today.
    func refreshDetailOffPage() async {
        let today = DayBoundaries.dayString(Date())
        guard !isShowingSampleWeek, ReaderTick.rebuildsDetail(
            day: todayDetail?.day, page: readerSelection, pageIsVisible: readerIsVisible, today: today
        ) else { return }
        readerCache.dropHoldingToday(today)
        let epoch = readerCacheEpoch
        let document = await readerBuild(.day(today)).value
        // A delete, or a swap to the sample week, while it was read.
        guard readerCacheEpoch == epoch else { return }
        refreshTodayDetail(from: document)
    }

    /// UX 2: what you deleted leaves the page you are on at once, whichever day it is, and the
    /// detail window with it. The sample week is another database, which no delete touches.
    func reloadReaderAfterErase() async {
        guard !isShowingSampleWeek else { return }
        readerLoad?.cancel()
        resetReaderCache()
        await refreshReaderIndex()
        if let selection = readerSelection {
            let document = await readerBuild(selection).value
            if readerSelection == selection, !isShowingSampleWeek {
                // Today's bars settle on their own spring inside this; the rest crossfades.
                withAnimation(Theme.Motion.crossfade) { readerDocument = document }
                readerLoading = false
            }
        }
        guard let open = todayDetail, readerDocument?.selection != .day(open.day) else { return }
        refreshTodayDetail(from: await readerBuild(.day(open.day)).value)
    }

    /// The window's ‹ ›: the bar before or after, round the ends.
    func stepTodayDetail(by offset: Int) {
        todayDetail = todayDetail?.stepped(by: offset)
    }

    /// A click on the first-summary banner: the reader, on your own Today page. The banner can
    /// be clicked from Notification Center long after, with the sample week re-opened from
    /// Settings, so it leaves the sample (leaving lands on Today by itself). The debounced
    /// timeline rebuild is run first, so a click inside its five seconds does not open on an
    /// empty day.
    ///
    /// The window comes up already turned to today: the page it was left on is not drawn first,
    /// and today's bars settle once the fresh numbers are in.
    func openToday() {
        closeSettings()
        let sample = isShowingSampleWeek
        let page = ReaderSelection.day(DayBoundaries.dayString(Date()))
        if !sample { turnToToday(page) }
        openWindow(id: AppModel.readerWindowID)
        Task { [weak self] in
            await self?.timeline?.flush()
            guard let self else { return }
            if sample { return self.exitSampleWeek() }
            await self.refreshReaderIndex()
            // Somebody who has already gone to another page is left there.
            guard self.readerPlace == .today, self.readerSelection == page else { return }
            // A build begun before the flush read the day as it was.
            self.readerBuilds[page] = nil
            self.showToday()
        }
    }

    private func turnToToday(_ page: ReaderSelection) {
        readerPlace = .today
        // Out of sight, the old page goes; on screen, it stays up and turns into today.
        if !readerIsVisible, readerDocument?.selection != page { readerDocument = nil }
        guard readerSelection != page else { return }
        readerSelection = page
        // Today is not in the index as last read: its page waits for the read `openToday` is
        // about to do, rather than saying nothing was recorded.
        if case let .day(day) = page, readerEntries[day]?.hasTimeline != true {
            readerLoad?.cancel()
            readerLoading = true
        }
    }

    /// Selects, and reloads even when the same row was already selected: a reload asked for is
    /// a fresh read, never the page kept from before.
    func select(_ selection: ReaderSelection) {
        if readerSelection == selection {
            readerCache.remove(selection)
            loadReaderDocument()
        } else {
            readerSelection = selection
        }
    }

    /// No page is picked yet: the newest one of whichever rail item the window is on.
    private func landReader() {
        if readerPlace == .weeks { show(.weeks) } else { showToday() }
    }

    /// `ReaderView` appeared. The window opens by more ways than `openReader` (at launch, from
    /// the Dock tile, from the open shortcut), and those pick no page, so Today drew its empty
    /// line until a trip to Weeks and back picked a day. Whatever opened it, a first open lands
    /// on a page.
    ///
    /// A window left on today and opened on a later day opens on the new one, with no look at the
    /// old one first; left on today and opened the same day, it reads today again at once rather
    /// than at the next minute.
    func readerAppeared() async {
        let today = DayBoundaries.dayString(Date())
        if readerFollowsToday, readerFollow.next(from: readerSelection, today: today) != nil {
            readerSelection = nil
            readerFocusDay = today
            readerLoading = true
        }
        let left = readerSelection
        await refreshReaderIndex()
        guard let open = readerSelection else {
            landReader()
            return
        }
        // `openToday` is reading today in: the page waits for that, and never says nothing was
        // recorded in between.
        if readerLoading, open == .day(today), readerEntries[today]?.hasTimeline != true { return }
        guard open == left, ReaderTick.decide(open: open, today: today).rebuildDocument else { return }
        readerCache.dropHoldingToday(today)
        loadReaderDocument()
    }

    /// The sample week and the tour choose their own pages.
    private var readerFollowsToday: Bool { !isShowingSampleWeek && tour.state == nil }

    /// The open page moves on with the calendar: one that held today turns to the new day (or the
    /// new week) once that has something in it, sliding as any turn does. True when it turned.
    func rollReaderToToday() -> Bool {
        let today = DayBoundaries.dayString(Date())
        readerFollow.look(at: readerSelection, today: today)
        guard readerFollowsToday,
              let next = readerFollow.next(from: readerSelection, today: today) else { return false }
        switch next {
        case let .day(day):
            guard readerWeeks.contains(where: { $0.days.contains { $0.day == day } }) else { return false }
        case let .week(monday):
            guard readerWeeks.contains(where: { $0.monday == monday }) else { return false }
        }
        readerSelection = next
        return true
    }

    /// `ReaderView` appeared or went away. The window is the only thing that knows.
    func readerWindow(isVisible: Bool) {
        readerIsVisible = isVisible
        if !isVisible { readerBarsStand = false }
        // G4: "Your day has started." is said on the first Today you see after it, then not again.
        if !isVisible, !isShowingSampleWeek { firstSummaryJustArrived = false }
    }

    /// G4 and I7: your own Today before anything was ever summarized, after the welcome: a live
    /// waiting page rather than an empty one. It also covers the moment between the first summary
    /// landing and its day being read in, so the page goes from waiting straight to the first bar
    /// and never says "Nothing recorded on this day yet." in between.
    var waitingForFirstSummary: Bool {
        guard setupProgress.onboarded, !isShowingSampleWeek else { return false }
        return !sampleWeekHandedOff || firstSummaryJustArrived
    }

    /// The day before / after the selected one, in sidebar order. Bound to ⌘← and ⌘→.
    ///
    /// #244: stepping off the oldest *loaded* day loads the page behind it and lands on the next
    /// day, rather than returning silently with history still to reach. At the oldest day there
    /// is, it stops, and the line under the list says why.
    func stepReader(by offset: Int) {
        let days = readerWeeks.flatMap(\.days).map(\.day)
        guard !days.isEmpty else { return }
        guard case let .day(current)? = readerSelection, let index = days.firstIndex(of: current)
        else { return select(.day(days[0])) }
        let next = index + offset
        if days.indices.contains(next) { return select(.day(days[next])) }
        guard offset > 0, readerPaging.hasEarlier, !readerPaging.isLoadingEarlier else { return }
        Task { [weak self] in
            await self?.loadEarlierDays()
            guard let self else { return }
            let loaded = self.readerWeeks.flatMap(\.days).map(\.day)
            guard loaded.indices.contains(next) else { return }
            self.select(.day(loaded[next]))
        }
    }

    // MARK: The rail (reader redesign)

    /// A rail item, or its ⌘1 and ⌘2. #286: a rail place always leaves Settings, whichever page it
    /// lands on, and Weeks out of Settings is the week you were reading.
    func openFromRail(_ place: ReaderPlace) {
        let leavingSettings = settingsSection != nil
        closeSettings()
        if place == .today {
            showToday()
        } else {
            show(place, leavingSettings: leavingSettings)
        }
    }

    /// A rail item was clicked. Today lands back on the day the reader was on; Weeks shows the
    /// week around it, or this week when Weeks was already up. Coming out of Settings, Weeks is
    /// the week you were reading, where you left it.
    func show(_ place: ReaderPlace, leavingSettings: Bool = false) {
        let wasOnWeeks = readerPlace == .weeks
        readerPlace = place
        // Going somewhere yourself ends the way back to the week.
        readerBackToWeek = nil
        readerWeekReturnDay = nil
        // The rail's Weeks opens at the top; only Back to week returns to where you were.
        readerWeekScrollRestore = nil
        // #357: a step of the tour may be waiting for this page, whichever way it arrived.
        defer { tourSawPlace(place) }
        let fallback = readerFocusDay ?? readerWeeks.first?.days.first?.day
        switch place {
        case .weeks:
            if let monday = tourWeekMonday { return select(.week(monday)) }
            let today = DayBoundaries.dayString(Date())
            let landing = ReaderTodayLink.weeksLanding(
                from: readerSelection, onWeeks: wasOnWeeks, leavingSettings: leavingSettings,
                thisWeek: ReaderTodayLink.thisWeek(today: today, mondays: readerWeeks.map(\.monday)),
                around: ISOWeek.containing(dayString: fallback ?? today)?.start
            )
            guard let landing else { return }
            if wasOnWeeks, leavingSettings {
                if readerWeekScroll?.monday == landing { readerWeekScrollRestore = readerWeekScroll?.anchor }
            } else if wasOnWeeks {
                readerWeekToTop += 1
            }
            select(.week(landing))
        case .today:
            if case .day? = readerSelection { return }
            if let fallback { select(.day(fallback)) }
        }
    }

    /// The rail's Today: back to today, or to the newest day there is when today has nothing.
    func showToday() {
        readerPlace = .today
        let today = DayBoundaries.dayString(Date())
        let days = readerWeeks.flatMap(\.days).map(\.day)
        let day = days.contains(today) || days.isEmpty ? today : days[0]
        select(.day(day))
        // An older day here only stands in for today, so the page still moves on to it.
        readerFollow.stand(in: day)
        // Today asked for by name is not a step inside the week, even when it is in it.
        readerBackToWeek = nil
    }

    /// E3: T on the keyboard. On Today, the rail's Today; on Weeks, back to this week.
    func showTodayFromKeyboard() {
        guard readerPlace == .weeks else { return showToday() }
        let today = DayBoundaries.dayString(Date())
        guard let monday = ReaderTodayLink.thisWeek(today: today, mondays: readerWeeks.map(\.monday))
        else { return }
        select(.week(monday))
    }

    /// Whether Weeks on `monday` offers Back to this week.
    func readerOffersBackToThisWeek(from monday: String) -> Bool {
        ReaderTodayLink.offersBackToThisWeek(
            monday: monday, today: DayBoundaries.dayString(Date()), mondays: readerWeeks.map(\.monday)
        )
    }

    /// E7: true once, the first time a day's chart is up outside the tour: the arrow hint may
    /// show, and is written down as shown at once, so it never shows again.
    func readerClaimsArrowHint() -> Bool {
        guard tour.state == nil, let db else { return false }
        let store = AppStateStore(db)
        guard ReaderArrowHint.isDue(in: store) else { return false }
        try? ReaderArrowHint.record(in: store)
        return true
    }

    /// E3: whether the Today page on `day` offers Back to today.
    func readerOffersBackToToday(from day: String?) -> Bool {
        ReaderTodayLink.offersBackToToday(
            day: day, today: DayBoundaries.dayString(Date()),
            days: readerWeeks.flatMap(\.days).map(\.day)
        )
    }

    /// A day header on the Weeks grid: that day's Today page.
    /// E6: from a block or a meeting chip, the day opens with that block's bar pinned, on the
    /// time that was clicked (UX 26).
    func openDayFromWeek(_ day: String, opening focus: WaterfallFocus? = nil) {
        let back = ReaderTodayLink.weekReturn(from: readerSelection)
        readerOpenBar = focus
        // The card opens beside a bar already standing, even on the first Today of this opening.
        if focus != nil { readerBarsStand = true }
        readerPlace = .today
        select(.day(day))
        readerBackToWeek = back
    }

    /// Back to week, on a day a click on Weeks opened: that week again, scrolled where it was,
    /// with the day you were on washed for a moment.
    func backToWeek() {
        guard let back = readerBackToWeek else { return }
        if case let .day(day)? = readerSelection { readerWeekReturnDay = day }
        readerBackToWeek = nil
        // Gone back before the bar was pinned: it must not open on a later visit to that day.
        readerOpenBar = nil
        readerWeekScrollRestore = readerWeekScroll?.monday == back.monday ? readerWeekScroll?.anchor : nil
        readerPlace = .weeks
        tourSawPlace(.weeks)
        select(.week(back.monday))
    }

    /// Weeks' ‹ ›: the week before or after, among the weeks that have days. Positive is older,
    /// the same direction `stepReader` counts in.
    func stepWeek(by offset: Int) {
        let mondays = readerWeeks.map(\.monday)
        guard case let .week(monday)? = readerSelection,
              let index = mondays.firstIndex(of: monday) else { return }
        let next = index + offset
        if mondays.indices.contains(next) { return select(.week(mondays[next])) }
        guard offset > 0, readerPaging.hasEarlier, !readerPaging.isLoadingEarlier else { return }
        Task { [weak self] in
            await self?.loadEarlierDays()
            guard let self else { return }
            let loaded = self.readerWeeks.map(\.monday)
            guard loaded.indices.contains(next) else { return }
            self.select(.week(loaded[next]))
        }
    }

    /// Whether ‹ or › has anywhere to go, for the chevrons' disabled state.
    func canStepReader(by offset: Int) -> Bool {
        switch readerSelection {
        case let .day(day)?:
            let days = readerWeeks.flatMap(\.days).map(\.day)
            guard let index = days.firstIndex(of: day) else { return false }
            return days.indices.contains(index + offset) || (offset > 0 && readerPaging.hasEarlier)
        case let .week(monday)?:
            let mondays = readerWeeks.map(\.monday)
            guard let index = mondays.firstIndex(of: monday) else { return false }
            return mondays.indices.contains(index + offset) || (offset > 0 && readerPaging.hasEarlier)
        default:
            return false
        }
    }

    /// The sidebar's **Earlier days** row: the page behind the loaded window, appended in place
    /// with the selection kept (#244).
    func loadEarlierDays() async {
        guard let page = readerPaging.earlier, !readerPaging.isLoadingEarlier else { return }
        readerPaging.isLoadingEarlier = true
        readerPaging.loadedFrom = page.after
        readerPaging.pagesLoaded += 1
        await refreshReaderIndex()
        readerPaging.isLoadingEarlier = false
    }

    /// Reads the day index off the main actor, for the pages the sidebar has loaded and no more.
    ///
    /// #244: the read is a date window rather than a row limit. A `LIMIT` is applied after the
    /// grouping, so the old unbounded call grouped every capture row ever written to return the
    /// newest 120 days — on every reader tick a window was open — and day 121 was unreachable
    /// from the UI at all. The window is served by `idx_captures_captured_at`; what is behind it
    /// is one more bounded read, so the **Earlier days** row can say how many days it would add.
    func refreshReaderIndex() async {
        guard let db = readerDB else { return }
        // #349: an index read from one database is not drawn over the other's.
        let sample = isShowingSampleWeek
        let loaded = await readReaderIndex(db, paging: readerPaging)
        guard isShowingSampleWeek == sample else { return }
        applyReaderIndex(loaded)
        if let open = readerDocument, open.selection == readerSelection, !readerLoading,
           readerCache.shouldReadAgain(open, index: readerEntries, today: DayBoundaries.dayString(Date())) {
            loadReaderDocument()
        }
    }

    /// The read half of `refreshReaderIndex`, which changes nothing on screen: the sample week's
    /// way out reads your own days with it before it swaps them in.
    func readReaderIndex(_ db: Database, paging: ReaderPaging) async -> ReaderIndexLoad {
        let today = DayBoundaries.dayString(Date())
        let labels = readerLabels
        return await Task.detached(priority: .userInitiated) { () -> ReaderIndexLoad in
            let index = DayIndex(db)
            var result = ReaderIndexLoad()
            result.oldestRecordedDay = (try? index.oldestDay()) ?? nil
            let newest = ((try? index.newestDay()) ?? nil) ?? today
            // The first page is re-derived from today on every refresh: its window has no upper
            // bound, so a window pinned at the first load would keep growing as days are
            // recorded, and the row limit would start clipping its oldest days out of a list
            // that still claims to cover them. Only a window a person actually paged back is
            // kept where they put it.
            if let from = paging.loadedFrom, paging.pagesLoaded > 1 {
                result.loadedFrom = from
                result.pagesLoaded = paging.pagesLoaded
            } else {
                result.loadedFrom = ReaderPaging.firstWindow(newest: max(newest, today)).after
                result.pagesLoaded = 1
            }
            let from = result.loadedFrom ?? today
            // Sized from the window, never under the pages loaded, so the limit cannot cut a day
            // out of the stretch the sidebar says it is showing.
            let entries = (try? index.entries(
                limit: max(
                    ReaderPaging.pageDays * result.pagesLoaded,
                    ReaderPaging.dayCount(from: from, to: max(newest, today))
                ),
                after: from,
                labels: labels
            )) ?? []
            result.entries = entries
            // What the next page would hold. Empty windows are walked over — a month nobody used
            // the Mac in is not the end of the history — and the walk stops at the first day
            // there is.
            if let oldest = result.oldestRecordedDay, oldest < from {
                var window = ReaderPaging.previousWindow(loadedFrom: from)
                while window.before >= oldest {
                    let days = (try? index.recordedDays(
                        limit: ReaderPaging.pageDays,
                        after: max(window.after, oldest),
                        before: window.before
                    )) ?? []
                    if !days.isEmpty {
                        result.earlier = ReaderPage(
                            after: window.after, before: window.before, days: days.count
                        )
                        break
                    }
                    window = ReaderPaging.previousWindow(loadedFrom: window.after)
                }
            }
            return result
        }.value
    }

    /// The apply half: the loaded pages become the sidebar's, in one go.
    func applyReaderIndex(_ loaded: ReaderIndexLoad) {
        readerEntries = Dictionary(
            loaded.entries.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first }
        )
        readerWeeks = ReaderIndex.weeks(entries: loaded.entries)
        readerPaging.loadedFrom = loaded.loadedFrom
        readerPaging.pagesLoaded = loaded.pagesLoaded
        readerPaging.earlier = loaded.earlier
        readerPaging.oldestRecordedDay = loaded.oldestRecordedDay
        readerIndexLoaded = true
    }

    /// Shows the page for whatever is selected: the one already built when its days have not
    /// moved since, else a fresh build. Cancels the load in flight, so clicking down a week of
    /// days does not queue a week of renders. Either way the pages one step either side are
    /// built next, so the next ‹ › lands at once.
    func loadReaderDocument() {
        readerLoad?.cancel()
        guard let selection = readerSelection else {
            readerDocument = nil
            return
        }
        if let kept = readerCache.document(for: selection, index: readerEntries) {
            readerLoad = nil
            readerDocument = kept
            readerLoading = false
            buildReaderNeighbours(of: selection)
            return
        }
        readerLoading = true
        let build = readerBuild(selection)
        readerLoad = Task { [weak self] in
            let document = await build.value
            guard let self, !Task.isCancelled else { return }
            self.readerDocument = document
            self.readerLoading = false
            self.buildReaderNeighbours(of: selection)
        }
    }

    /// The build of `selection`'s page: the one already in flight, or a new one that keeps its
    /// page in `readerCache` when it is done.
    private func readerBuild(_ selection: ReaderSelection) -> Task<ReaderDocument?, Never> {
        if let running = readerBuilds[selection] { return running }
        let entries = readerEntries
        let sample = isShowingSampleWeek
        let epoch = readerCacheEpoch
        let db = readerDB
        let build = Task { [weak self] () -> ReaderDocument? in
            guard let self else { return nil }
            let document: ReaderDocument? = if let db {
                await self.buildReaderDocument(selection, db: db)
            } else {
                nil
            }
            // A swap to or from the sample week while this ran: neither database keeps it, and
            // the swap already emptied `readerBuilds`.
            guard self.isShowingSampleWeek == sample else { return nil }
            // A delete while this ran: it read what is gone, and `readerBuilds` is another's.
            guard self.readerCacheEpoch == epoch else { return document }
            self.readerBuilds[selection] = nil
            if let document { self.readerCache.store(document, builtFrom: entries) }
            return document
        }
        readerBuilds[selection] = build
        return build
    }

    /// The pages ‹ and › would open from `selection`, built ahead when they are not kept yet.
    private func buildReaderNeighbours(of selection: ReaderSelection) {
        let neighbours = ReaderDocumentCache.neighbours(
            of: selection,
            days: readerWeeks.flatMap(\.days).map(\.day),
            mondays: readerWeeks.map(\.monday)
        )
        for neighbour in neighbours
        where readerCache.document(for: neighbour, index: readerEntries) == nil {
            _ = readerBuild(neighbour)
        }
    }

    /// Forgets every kept page and every build in flight: the reader moved to another database.
    func resetReaderCache() {
        readerCache.removeAll()
        readerBuilds = [:]
        readerCacheEpoch += 1
    }

    /// A document read from `db`, whatever the reader is showing.
    func buildReaderDocument(
        _ selection: ReaderSelection, db: Database
    ) async -> ReaderDocument? {
        switch selection {
        case let .week(monday):
            let week = ISOWeek.parse(monday) ?? ISOWeek.containing(dayString: monday)
            var calendar: WeekCalendar.Week?
            if let week { calendar = await weekViews(week, db: db) }
            var document = ReaderDocument(
                selection: selection,
                kind: .weekly,
                title: DayTitle.of(
                    kind: .weekly, periodStart: monday, periodEnd: week?.end ?? monday
                ),
                calendar: calendar
            )
            document.readFailed = week != nil && calendar == nil
            return document
        case let .day(day):
            let read = await dayViews(day: day, db: db)
            var document = ReaderDocument(
                selection: selection,
                kind: .daily,
                title: DayTitle.of(kind: .daily, periodStart: day, periodEnd: day),
                waterfall: read.chart
            )
            document.readFailed = read.failed
            return document
        }
    }

    /// The Today page's waterfall, off the day's `DailyStats`.
    ///
    /// `StatsService.daily` is six store reads and the whole aggregation pass, so it runs off the
    /// main actor: the reader must not stutter on a click. The taxonomy the labels come from is
    /// read before the hop. The store says whether the day has anything, never the index: that
    /// holds only the loaded pages, and a day opened from outside them drew an empty page.
    private func dayViews(day: String, db: Database) async -> (chart: Waterfall?, failed: Bool) {
        let labels = readerLabels
        let service = statsService(db)
        // Only while summaries have stopped: a screenshot in the ordinary queue is a minute from
        // its app, and a bar for it would come and go all day.
        let stopped = readerWaiting(for: day)?.cause?.isProblem == true
        let back = stopped ? summariesReturn : nil
        let interval = config.captureIntervalSeconds
        return await Task.detached(priority: .userInitiated) { () -> (chart: Waterfall?, failed: Bool) in
            do {
                let stats = try service.daily(day: day)
                guard !stats.isEmpty else { return (nil, false) }
                // The day's blocks too: each bar's tooltip says what you were doing in that app
                // (#357). Its whole week's, for the colours Weeks draws the same apps in.
                let store = ActivityBlockStore(db)
                let blocks = try store.fetch(day: day)
                var colors = AppColors()
                if let week = ISOWeek.containing(dayString: day) {
                    var byDay: [String: [ActivityBlock]] = [:]
                    for other in week.days { byDay[other] = other == day ? blocks : try store.fetch(day: other) }
                    colors = WeekCalendar.colors(week: week, blocksByDay: byDay, labels: labels)
                }
                let now = Date()
                let chart = Waterfall.of(stats, labels: labels, blocks: blocks, week: colors, now: now)
                guard stopped, let chart else { return (chart, false) }
                let frames = try DescribeQueries(db).waitingFrames(day: day, fallback: interval)
                return (chart.adding(
                    waiting: frames, back: back, now: now,
                    timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent), false)
            } catch {
                return (nil, true)
            }
        }.value
    }

    /// The taxonomy's names, for your own days and the sample's alike: the sample's apps are
    /// named, and so coloured, exactly as a real day's are (#357).
    private var readerLabels: TimelineLabels {
        taxonomy.map { TimelineLabels.from($0.current) } ?? TimelineLabels()
    }

    /// The Weeks grid: the week's stats for its numbers, and each day's blocks for its top apps,
    /// where the colours go and where the meeting chips go. No previous week: the grid compares nothing.
    /// Nil when the store could not be read, never a week drawn empty because of it.
    private func weekViews(_ week: ISOWeek, db: Database) async -> WeekCalendar.Week? {
        let labels = readerLabels
        let service = statsService(db)
        return await Task.detached(priority: .userInitiated) {
            guard let stats = try? service.weekly(week, includePreviousWeek: false) else { return nil }
            var blocks: [String: [ActivityBlock]] = [:]
            for day in week.days {
                guard let read = try? ActivityBlockStore(db).fetch(day: day) else { return nil }
                blocks[day] = read
            }
            return WeekCalendar.build(
                week: week, stats: stats, blocksByDay: blocks, labels: labels
            )
        }.value
    }

    /// Every day with something recorded, however far back, for the month under the date.
    func allRecordedDays() async -> [String]? {
        guard let db = readerDB else { return nil }
        return await Task.detached(priority: .userInitiated) { try? DayIndex(db).allRecordedDays() }.value
    }

    /// The newest moments that hold every word of `query`, off the main actor.
    func findMoments(_ query: String) async -> [MomentHit] {
        guard let db = readerDB else { return [] }
        let search = MomentSearch(db, labels: readerLabels, redactor: TextRedactor(config: config))
        return await Task.detached(priority: .userInitiated) { (try? search.newest(query)) ?? [] }.value
    }
}

/// One read of the day index: the loaded pages, and what is behind them (#244). Assembled off the
/// main actor and applied in one go, so the sidebar never draws half a page.
struct ReaderIndexLoad: Sendable {
    var entries: [DayIndexEntry] = []
    var loadedFrom: String?
    var pagesLoaded = 0
    var earlier: ReaderPage?
    var oldestRecordedDay: String?
}
