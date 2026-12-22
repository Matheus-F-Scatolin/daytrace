import Foundation
import WorklensCore

/// What floats over a reading page, one at a time.
enum ReaderOverlay: Equatable {
    /// The month under the date (UX 18).
    case calendar
    /// The ⌘F field (UX 19).
    case find
}

/// Going straight to a day, wherever it is in your history: from the month under the date, from a
/// moment ⌘F found, from a bar on the usage chart.
@MainActor
extension AppModel {
    /// Opens `overlay`, or closes it when it is the one up. Nothing opens over Settings, over the
    /// tour, or before there is a day to look at.
    func toggleReaderOverlay(_ overlay: ReaderOverlay) {
        guard readerOverlay != overlay else { return readerOverlay = nil }
        guard settingsSection == nil, tour.state == nil, readerHasDays else { return }
        readerOverlay = overlay
    }

    /// UX 42: a day clicked on the usage chart, on Today.
    func openDay(_ day: String) {
        Task { await go(to: .day(day)) }
    }

    /// The page `selection` names, loading the history between when it is further back than the
    /// reader has read. Out of Settings the page is built first, so the one it was left on is not
    /// drawn on the way.
    ///
    /// Another jump, or a page you turned to yourself while the history was being read, wins.
    func go(to selection: ReaderSelection) async {
        readerJump += 1
        let jump = readerJump
        let left = readerSelection
        if readerPaging.loadedFrom == nil { await refreshReaderIndex() }
        let far = readerPaging.reaching(selection.firstDay)
        if far != readerPaging {
            readerPaging = far
            await refreshReaderIndex()
        }
        guard jump == readerJump, readerSelection == left else { return }
        readerOverlay = nil
        readerWeekReturnDay = nil
        readerWeekScrollRestore = nil
        readerOpenBar = nil
        if case .day = selection { readerPlace = .today } else { readerPlace = .weeks }
        if readerSelection != selection { select(selection) }
        // Picked by name, so there is no week to go back to, even inside the same one.
        readerBackToWeek = nil
        guard settingsSection != nil else { return }
        await readerLoad?.value
        guard jump == readerJump, readerSelection == selection else { return }
        closeSettings()
    }

    /// UX 19: a result opens its day on Today and, beside it, the detail window on that app,
    /// scrolled to the moment. A day with no chart to open just shows the day.
    func openMoment(_ hit: MomentHit) {
        readerOverlay = nil
        Task {
            let page = ReaderSelection.day(hit.day)
            await go(to: page)
            await readerLoad?.value
            let opening = (todayDetail?.found?.opening ?? 0) + 1
            let found = FoundMoment(appKey: hit.appKey, start: hit.start, opening: opening)
            guard readerSelection == page, readerDocument?.selection == page,
                  let chart = readerDocument?.waterfall, let index = found.barIndex(in: chart)
            else { return }
            openTodayDetail(day: hit.day, chart: chart, index: index, found: found)
        }
    }
}

private extension ReaderSelection {
    var firstDay: String {
        switch self {
        case let .day(day): return day
        case let .week(monday): return monday
        }
    }
}
