import AppKit
import Foundation
import SwiftUI
import WorklensCore

/// The sample week (#349) and its handoff to your first real summary (#350).
///
/// The sample is its own database (`SampleWeek.directory`), and the reader is the only thing in
/// the app that is ever pointed at it: `readerDB` is what `AppModel+Reader.swift` reads, and
/// every other service (capture, describe, search, cost, retention, deletes, the MCP server and
/// the CLI) keeps using the real ledger. The rules about when to show it and when to hand over
/// are `SampleWeekHandoff`'s, in `WorklensCore`, with their tests.
///
/// The stored state is in `AppModel.swift`, beside the reader's; this file is its only writer.
@MainActor
extension AppModel {
    /// The database the reader reads: the sample's while it is shown, the ledger otherwise.
    var readerDB: Database? { isShowingSampleWeek ? sampleWeekDB : db }

    /// The ribbon's second line, or nil while the welcome is still open or once the handoff to
    /// your own days has happened.
    var sampleWeekStatusLine: String? {
        SampleWeekHandoff.statusLine(
            setup: setupProgress, handedOff: sampleWeekHandedOff,
            scheduler: state.scheduler, locale: .autoupdatingCurrent
        )
    }

    /// I7: the sample is on its way but not built yet, so the ribbon says it is opening.
    var sampleWeekOpening: Bool { isShowingSampleWeek && sampleWeekDB == nil }

    /// The waiting page's line when something keeps your first summary from arriving (G4).
    var firstSummaryInTheWay: String? {
        SampleWeekHandoff.inTheWay(setup: setupProgress, scheduler: state.scheduler, locale: .autoupdatingCurrent)
    }

    /// The ribbon's **Continue setting up** (I1): a step of the welcome is still off and the
    /// window is not already open.
    var sampleWeekSetupLeft: Bool {
        setupProgress.firstPageStillOff != nil && !setupWindowVisible
    }

    /// **Continue setting up**: the welcome window, on the first step still off. The sample
    /// stays where it is behind it.
    func continueSetup() {
        guard let page = setupProgress.firstPageStillOff else { return }
        setupPage = page
        openWindow(id: AppModel.setupWindowID)
    }

    // MARK: The seam (#349): other issues call these three by name

    /// Builds the sample database if needed, points the reader at it and lands on Today.
    func showSampleWeek() {
        closeSettings()
        Task { [weak self] in await self?.presentSampleWeek() }
    }

    /// Points the reader back at the real ledger. Leaving by hand also means the sample is not
    /// shown by itself again; Settings → Advanced still brings it back.
    func leaveSampleWeek() {
        if let db, !sampleWeekHandedOff {
            try? AppStateStore(db).setDate(SampleWeekHandoff.Key.leftAt, Date())
        }
        exitSampleWeek()
    }

    // MARK: Launch

    /// Decided once, before capture starts: show the sample, stay closed, or record an install
    /// that already has summaries as handed over, so it is never told its day has started.
    func prepareSampleWeek() {
        guard let db else { return }
        let facts = SampleWeekHandoff.Facts.read(db)
        switch SampleWeekHandoff.atLaunch(facts) {
        case .nothing:
            sampleWeekHandedOff = true
        case .recordSilently:
            try? AppStateStore(db).setDate(SampleWeekHandoff.Key.handedOffAt, Date())
            sampleWeekHandedOff = true
            Log.ui.info("sample week: this install already has summaries; recorded as handed over")
        case .handOver:
            // Your first summaries landed while the app was not watching: the same one banner.
            sampleWeekHandedOff = true
            try? AppStateStore(db).setDate(SampleWeekHandoff.Key.handedOffAt, Date())
            Log.ui.info("sample week: your first summaries arrived while closed; handing over")
            // At launch the notification status is not read yet: read it before deciding.
            Task { [weak self] in
                await self?.refreshNotificationStatus()
                self?.postSampleWeekBanner()
            }
            removeSampleFolderIfHandedOff()
        case .stayClosed:
            sampleWeekHandedOff = false
        case .show:
            sampleWeekHandedOff = false
            Log.ui.info("sample week: nothing summarized yet, so the reader opens on the sample")
            Task { [weak self] in await self?.presentSampleWeek() }
        }
    }

    // MARK: Showing and leaving

    /// One build at a time: a second call while the first is still writing (the launch's
    /// auto-show racing a tour's `showSampleWeek()`, say) waits on that build instead of
    /// starting another on the same folder, and whichever call resumes first adopts it.
    /// `now` is the clock the week is built for; `render-demo --date` pins it so the README's
    /// pictures come out the same every time (I3).
    func presentSampleWeek(now: Date = Date()) async {
        if isShowingSampleWeek, sampleWeekDB != nil {
            showToday()
            return
        }
        if !isShowingSampleWeek {
            isShowingSampleWeek = true
            clearReaderForSwap()
        }
        let build = sampleWeekBuild ?? startSampleWeekBuild(now: now)
        let result = await build.result
        if sampleWeekBuild == build { sampleWeekBuild = nil }
        // Left while it was being built (exiting already went back to your days), or another
        // call already adopted this build.
        guard isShowingSampleWeek, sampleWeekDB == nil else { return }
        switch result {
        case .success(let sample):
            sampleWeekDB = sample
        case .failure(let error):
            Log.ui.warn("sample week: could not build it; the reader stays on your own days")
            Log.ui.debug("sample week build failed: \(error)")
            isShowingSampleWeek = false
        }
        await refreshReaderIndex()
        landAfterSampleSwap()
    }

    /// Today, unless a tour moved on while the sample was being built: then the stop it is on.
    private func landAfterSampleSwap() {
        if tour.isRunning, let place = tour.state?.stop.readerPlace, place != .today {
            show(place)
        } else {
            showToday()
        }
    }

    /// Rebuilt on every show: the dates move with today, and a few hundred rows are cheaper to
    /// write again than to keep in step. Waits for a pending removal so it cannot delete the
    /// new folder.
    private func startSampleWeekBuild(now: Date) -> Task<Database, Error> {
        let dataDir = config.dataDir
        let removal = sampleWeekRemoval
        let build = Task.detached(priority: .userInitiated) {
            await removal?.value
            return try SampleWeek.rebuild(dataDir: dataDir, now: now)
        }
        sampleWeekBuild = build
        return build
    }

    /// Back to the real ledger, with a short fade, or none under Reduce Motion.
    func exitSampleWeek() {
        guard isShowingSampleWeek else { return }
        Task { [weak self] in await self?.fadeToYourDays() }
    }

    /// Your own index and Today are read while the sample is still on screen, then swapped in
    /// inside one animation, so the fade lands on your real Today rather than on a spinner.
    private func fadeToYourDays() async {
        guard let db else {
            isShowingSampleWeek = false
            sampleWeekDB = nil
            sampleWeekOffer = nil
            clearReaderForSwap()
            return
        }
        let loaded = await readReaderIndex(db, paging: ReaderPaging())
        let entries = Dictionary(
            loaded.entries.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let today = DayBoundaries.dayString(Date())
        let days = ReaderIndex.weeks(entries: loaded.entries).flatMap(\.days).map(\.day)
        let day = days.contains(today) || days.isEmpty ? today : days[0]
        let document = await buildReaderDocument(.day(day), db: db, entries: entries)
        // Left twice at once, or the other call already swapped.
        guard isShowingSampleWeek else { return }
        Theme.Motion.run(.layout) {
            readerLoad?.cancel()
            isShowingSampleWeek = false
            sampleWeekDB = nil
            sampleWeekOffer = nil
            sampleWeekOfferKept = false
            readerPaging = ReaderPaging()
            applyReaderIndex(loaded)
            readerPlace = .today
            readerSelection = .day(day)
            // Setting the selection started a load of the same page; this one is already read.
            readerLoad?.cancel()
            readerDocument = document
            readerLoading = false
        }
        removeSampleFolderIfHandedOff()
    }

    /// "Your day has started.": one banner, and if notifications are off nothing else, no menu
    /// notice and no nag. Its body quotes your first summary, so the first thing Daytrace tells
    /// you after the welcome is what it saw; a click opens the Today page. The quote is the
    /// stored summary, never a window title or a URL, and it is never logged: only the title is.
    private func postSampleWeekBanner() {
        // G8: the Ready page asked macOS a moment ago and the dialog is still up. Decided now,
        // the banner would be quiet (`.notAsked`) and spent; it waits for the answer instead.
        if FirstSummaryNotice.holdsBanner(askInFlight: firstSummaryAskInFlight) {
            firstSummaryBannerHeld = true
            return
        }
        let summary = db.flatMap(SampleWeekHandoff.firstSummary)
        postBanner(
            title: SampleWeekCopy.startedTitle,
            body: SampleWeekCopy.startedBody(quoting: summary),
            identifier: Notifier.sampleWeekHandoff,
            route: .today,
            mirrorAsNotice: false,
            // G8: the Ready page's switch decides it, through the same consent rule.
            moment: .firstSummary
        )
    }

    /// G8: the Ready page's dialog has been answered; a banner held for it goes through the
    /// consent rule now, once.
    func releaseHeldFirstSummaryBanner() {
        guard firstSummaryBannerHeld else { return }
        firstSummaryBannerHeld = false
        postSampleWeekBanner()
    }

    /// Rebuilt on demand, so the folder has no reason to stay once you have days of your own.
    /// A build still in flight is waited for first, so the folder is not deleted under it.
    private func removeSampleFolderIfHandedOff() {
        guard sampleWeekHandedOff, !isShowingSampleWeek else { return }
        let dataDir = config.dataDir
        let build = sampleWeekBuild
        sampleWeekRemoval = Task.detached(priority: .utility) {
            _ = await build?.result
            SampleWeek.remove(dataDir: dataDir)
        }
    }

    /// Everything the reader holds about the database it was reading, so nothing from one is
    /// drawn over the other while the next index loads.
    private func clearReaderForSwap() {
        readerLoad?.cancel()
        readerIndexLoaded = false
        readerWeeks = []
        readerEntries = [:]
        readerPaging = ReaderPaging()
        readerSelection = nil
        readerDocument = nil
        readerLoading = false
        readerPlace = .today
    }

    // MARK: The handoff (#350)

    /// The describe worker summarized a screenshot into the real ledger.
    ///
    /// Synchronous up to the flag, so two summaries landing together cannot both hand over.
    func sampleWeekSummaryArrived(provider: String) {
        guard !sampleWeekHandedOff, let db else { return }
        // Someone is looking at the reader right now, or a tour is walking them through it:
        // nothing is swapped under them (I1).
        let watching = (readerIsVisible && NSApp.isActive) || tour.isRunning
        let decision = SampleWeekHandoff.onSummary(
            provider: provider, isShowingSample: isShowingSampleWeek, handedOff: false,
            watching: watching
        )
        guard decision != .none else { return }
        if decision.record {
            Theme.Motion.run(.lift) {
                sampleWeekHandedOff = true
                // Said once on your Today, the next time it is on screen (G4).
                firstSummaryJustArrived = true
            }
            try? AppStateStore(db).setDate(SampleWeekHandoff.Key.handedOffAt, Date())
            Log.ui.info("sample week: your first summary arrived; handing over")
            // G4: the menu-bar lens blinks once, the one time this happens, wherever you are.
            MenuBarIconMotion.shared.shutter()
        }
        if decision.offer {
            // The quote is shown on the ribbon, never logged.
            let line = SampleWeekCopy.arrivedLine(quoting: SampleWeekHandoff.firstSummary(db))
            Theme.Motion.run(.select) { sampleWeekOffer = line }
        } else if readerIsVisible, !isShowingSampleWeek {
            // G4: your own Today is on screen, waiting (in front or behind another app): it fills
            // in now rather than at the next reader tick, and the first bar rises into it.
            Task { [weak self] in await self?.showFirstSummary() }
        }
        if decision.leave { exitSampleWeek() }
        if decision.notify { postSampleWeekBanner() }
        // Not on screen: the folder goes now. On screen, the fade removes it once it has swapped.
        removeSampleFolderIfHandedOff()
    }

    /// The ribbon's **Show my day** (I1): your Today, with the line that says it has started.
    func acceptSampleWeekOffer() {
        exitSampleWeek()
    }

    /// The ribbon's **Stay here** (I1): the offer stays, as one button.
    func keepSampleWeekOpen() {
        Theme.Motion.run(.select) { sampleWeekOfferKept = true }
    }

    /// The live waiting page's **Look at the sample week again** (I7).
    func lookAtSampleWeekAgain() {
        showSampleWeek()
    }

    /// Your first summary, on your own Today as it arrives (G4): the timeline's debounced rebuild
    /// is run now, the index read again, and the page lands on today, so the waiting line gives
    /// way to the first bar rising.
    private func showFirstSummary() async {
        await timeline?.flush()
        await refreshReaderIndex()
        guard !isShowingSampleWeek else { return }
        showToday()
    }
}
