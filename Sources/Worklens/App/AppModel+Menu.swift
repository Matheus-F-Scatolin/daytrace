import AppKit
import Foundation
import WorklensCore

/// What the menu asks of `AppModel` and nothing else asks for (#231).
///
/// The menu itself is `MenuContent`; every action it fires is a method `AppModel` already had.
/// These two are the glue the native menu adds: one thing to call when the menu opens, and the
/// one line the menu draws that is not already a `MenuModel` row.
@MainActor
extension AppModel {
    /// Called from `MenuContent.body`, which SwiftUI evaluates when the menu is *opened*.
    ///
    /// Today's numbers are two table reads, so they are asked for here rather than in the 30 s
    /// refresh loop (PLAN §1.6) — `refreshTodaySnapshot()` no-ops while the cached snapshot is
    /// younger than `TodaySnapshot.cacheSeconds`, and the read itself runs off the main actor.
    /// A menu opened before the first read has finished simply has no tally row.
    func menuWillOpen() {
        refreshTodaySnapshot()
    }

    /// The menu's tally row — `2h 05m active · 45m in meetings · $0.42 of $2.00` — or nil before
    /// anything is tracked today, where the row is left out rather than drawn empty.
    ///
    /// Nil while a configuration or storage fault has degraded the menu: the row under the
    /// status line is then the sentence that says what went wrong, carrying the remedies, and
    /// today's numbers are not the question at that moment.
    var menuTallyLine: String? { menuTally?.line }

    /// The tally row with what A8 adds on a plan: how full the Claude window it names is, for a
    /// small meter beside it, and what that percentage counts, for its tooltip. The ending is
    /// worked out when the menu opens, from the plan reading Settings → Usage shows too.
    var menuTally: (line: String, meter: Double?, help: String?)? {
        guard !menu.isDegraded, let today else { return nil }
        let ending = TallyEnding.make(
            order: SummaryProviders.effective(config), summaries: today.summaries,
            spendUSD: today.spendUSD, budgetUSD: today.budgetUSD, reading: claudePlan,
            model: config.claudeSummaryModel, stops: config.planStops, skips: summarySkips,
            now: Date(), timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
        )
        let line = today.tallyLine(ending: ending.clauses)
        guard !line.isEmpty else { return nil }
        return (line, ending.meter, ending.help)
    }

    /// A1: the confirmation row, picked now rather than at the last render, so `just now` is
    /// true and a row older than a minute is already gone when the menu opens.
    var menuConfirmation: MenuConfirmation? {
        MenuConfirmation.pick(state.notices, now: Date(), locale: state.locale)
    }

    // MARK: - The shortcut that opens Daytrace (#252)

    /// The second global hotkey. A menu-bar app that feels native answers a key press, and until
    /// this the only way into the reader was click-the-icon-then-⌘O.
    func registerOpenHotkey() {
        let spec = storedOpenHotkey() ?? HotkeySpec.defaultOpen
        guard !clashesWithOwnHotkey(spec, slot: .open) else {
            openHotkeyClashesWithPause = true
            return
        }
        openHotkeyClashesWithPause = false
        let ok = GlobalHotkey.shared.register(spec, slot: .open) { [weak self] in
            self?.frontHomeWindow()
        }
        openHotkey = ok ? spec : nil
        if !ok {
            note(error: NotificationCopy.hotkeyTaken(spec.display, opening: true), origin: .openHotkey)
        } else {
            resolve(.openHotkey)
        }
    }

    func storedOpenHotkey() -> HotkeySpec? {
        guard let db else { return nil }
        return (try? AppStateStore(db).getCodable(HotkeySpec.openKey)) ?? nil
    }

    /// F5: the open shortcut's `recordPauseHotkey`. Refused before anything is stored when the
    /// pause shortcut or another app already has the combination; the working binding stays.
    func recordOpenHotkey(_ spec: HotkeySpec) -> HotkeyRecording.Refusal? {
        if let refusal = HotkeyRecording.refusal(
            for: .open, hasModifier: spec.isUsable, sameAsOther: clashesWithOwnHotkey(spec, slot: .open)
        ) {
            return refusal
        }
        let ok = GlobalHotkey.shared.register(spec, slot: .open) { [weak self] in
            self?.frontHomeWindow()
        }
        guard ok else {
            registerOpenHotkey()
            objectWillChange.send()
            return .anotherApp
        }
        store(spec, under: HotkeySpec.openKey)
        openHotkeyClashesWithPause = false
        openHotkey = spec
        return nil
    }

    /// F5: Reset, which goes through the same check as a recording. Daytrace's own default is
    /// refused while the other shortcut holds it (or another app does), and the working binding
    /// stays; taken, the stored key is cleared so the default follows Daytrace's.
    func resetHotkey(_ slot: HotkeyRecording.Shortcut) -> HotkeyRecording.Refusal? {
        let refusal = slot == .pause
            ? recordPauseHotkey(HotkeySpec.defaultPause)
            : recordOpenHotkey(HotkeySpec.defaultOpen)
        if refusal == nil {
            store(nil, under: slot == .pause ? HotkeySpec.pauseKey : HotkeySpec.openKey)
        }
        return refusal
    }

    /// True when `spec` is what Daytrace's *other* shortcut is already registered with.
    ///
    /// `RegisterEventHotKey` answers a combination this same process owns with
    /// `eventHotKeyExistsErr` — the same code another app's claim produces — and by then
    /// `register(_:slot:)` has already dropped the binding it was replacing. So the question is
    /// asked here first: the row blames the right owner and the working shortcut survives.
    func clashesWithOwnHotkey(_ spec: HotkeySpec, slot: GlobalHotkey.Slot) -> Bool {
        spec == GlobalHotkey.shared.registered(slot == .pause ? .open : .pause)
    }

    func store(_ spec: HotkeySpec?, under key: String) {
        guard let db else { return }
        if let spec {
            try? AppStateStore(db).setCodable(key, spec)
        } else {
            try? AppStateStore(db).delete(key)
        }
    }

    /// What the open shortcut does: bring Daytrace forward and put the home window in front of
    /// whatever you were in. The same thing clicking the Dock tile does.
    func frontHomeWindow() {
        openWindow(id: AppModel.readerWindowID)
    }
}
