import Foundation
import Testing

@testable import WorklensCore

/// G6: the welcome window says each thing once, and its last page says what is still off.
@Suite("Welcome window: capture pill and the Ready page (G6)")
struct SetupReadyTests {
    // MARK: The pill

    /// The menu's Start capturing works while the window is open, so the pill reads the
    /// scheduler rather than the page.
    @Test("the pill follows the scheduler, not the window")
    func pillFollowsScheduler() {
        #expect(SetupCaptureBadge(scheduler: .stopped, setupPending: true) == .notYet)
        #expect(SetupCaptureBadge(scheduler: .paused(until: nil), setupPending: true) == .notYet)
        #expect(SetupCaptureBadge(scheduler: .permissionMissing, setupPending: true) == .notYet)
        for on in [SchedulerState.running, .idle, .locked, .asleep, .budgetExceeded] {
            #expect(SetupCaptureBadge(scheduler: on, setupPending: true) == .capturing, "\(on)")
            #expect(SetupCaptureBadge(scheduler: on, setupPending: false) == .capturing, "\(on)")
        }
        // Opened again from Settings, past setup, paused: "not yet" would be untrue.
        #expect(SetupCaptureBadge(scheduler: .paused(until: nil), setupPending: false) == nil)
        #expect(SetupCaptureBadge(scheduler: .stopped, setupPending: false) == nil)
    }

    @Test("the pill's words, with the old footer sentence as its hover text")
    func pillWords() {
        #expect(SetupCaptureBadge.notYet.label == "Not capturing yet")
        #expect(SetupCaptureBadge.capturing.label == "Capturing")
        #expect(SetupCaptureBadge.notYet.help == SetupCopy.nothingCapturedYet)
        #expect(SetupCaptureBadge.capturing.help.contains("keeps it running"))
    }

    // MARK: The Ready line

    @Test("Ready's line counts what is still off, and never says above")
    func readyLine() {
        let done = SetupProgress(screenRecording: true, summaries: true)
        let one = SetupProgress(screenRecording: false, summaries: true)
        let otherOne = SetupProgress(screenRecording: true, summaries: false)
        let two = SetupProgress(screenRecording: false, summaries: false)
        #expect(done.stillOff == 0)
        #expect(one.stillOff == 1 && otherOne.stillOff == 1)
        #expect(two.stillOff == 2)
        #expect(done.readyLine == "You\u{2019}re set. Here is where your days show up.")
        #expect(one.readyLine == "One thing is still off. Daytrace keeps offering it in the menu.")
        #expect(otherOne.readyLine == one.readyLine)
        #expect(two.readyLine == "Two things are still off. Daytrace keeps offering them in the menu.")
        for progress in [done, one, two] {
            #expect(!progress.readyLine.lowercased().contains("above"))
            #expect(SetupPage.ready.summary(for: progress) == progress.readyLine)
            // Every other page's line does not move with it.
            #expect(SetupPage.keys.summary(for: progress) == SetupPage.keys.summary)
        }
        #expect(SetupPage.ready.summary == done.readyLine)
    }

    // MARK: The checklist

    @Test("the checklist shows which step is off, and the calendar and Claude Desktop are optional until connected")
    func checklist() {
        let skipped = SetupProgress(screenRecording: false, summaries: false)
        let rows = skipped.readyChecklist(order: [])
        #expect(rows.map(\.item) == [.screenRecording, .summaries, .calendar, .claudeDesktop])
        #expect(rows.map(\.kind) == [.off, .off, .optional, .optional])
        #expect(rows[0].detail == "Off. The menu keeps offering it.")
        #expect(rows[1].detail == "None yet. Settings \u{2192} Connections has them.")
        #expect(rows[2].detail == "Not connected. Settings \u{2192} Connections has it.")
        #expect(rows[3].detail == "Adds Daytrace to its settings, to ask about your days.")

        let set = SetupProgress(screenRecording: true, summaries: true)
        let on = set.readyChecklist(order: [.claude])
        #expect(on.map(\.kind) == [.on, .on, .optional, .optional])
        #expect(on[0].detail == "On")
        #expect(on[1].detail == "Your Claude plan")

        // Ready: a Claude Desktop already pointed at this app is a check, not an optional plus
        // beside a Connected pill.
        let desktop = set.readyChecklist(order: [.claude], claudeDesktopConnected: true)
        #expect(desktop.map(\.kind) == [.on, .on, .optional, .on])
        #expect(desktop[3].detail == "Ask Claude about your days.")

        // Named, so a Google account that is not on this Mac shows as missing.
        let calendar = set.readyChecklist(
            order: [.claude], calendarConnected: true, calendarAccounts: ["iCloud", "Google"])[2]
        #expect(calendar.kind == .on)
        #expect(calendar.detail == "Meetings from iCloud, Google")
        let cloud = set.readyChecklist(order: [.claude], calendarConnected: true)[2]
        #expect(cloud.detail == "Your meetings show up in your day.")
    }

    @Test("Continue setting up opens the first step still off (I1)")
    func firstPageStillOff() {
        #expect(SetupProgress(screenRecording: false, summaries: false).firstPageStillOff == .screenRecording)
        #expect(SetupProgress(screenRecording: false, summaries: true).firstPageStillOff == .screenRecording)
        #expect(SetupProgress(screenRecording: true, summaries: false).firstPageStillOff == .keys)
        #expect(SetupProgress(screenRecording: true, summaries: true).firstPageStillOff == nil)
    }

    @Test("the summaries row names the way Daytrace tries first")
    func summariesDetail() {
        #expect(SetupCopy.summariesDetail([.codex]) == "Your ChatGPT plan")
        #expect(SetupCopy.summariesDetail([.gemini]) == "Your Gemini key")
        #expect(SetupCopy.summariesDetail([.claude, .gemini]) == "Claude first, then Gemini")
        #expect(
            SetupCopy.summariesDetail([.codex, .claude, .gemini])
                == "ChatGPT first, then Claude, then Gemini")
    }

    // MARK: The copy diet

    /// `docs/copy.md`: second person, no scores, no comparisons, no emoji, no dashes as
    /// punctuation; and one short line per page heading.
    @Test("every new line keeps the copy rules, and each page's line is one sentence or two")
    func copy() {
        var lines = [
            SetupCaptureBadge.notYet.label, SetupCaptureBadge.capturing.label,
            SetupCaptureBadge.capturing.help, SetupCopy.readerFromRing,
        ]
        for progress in [
            SetupProgress(screenRecording: true, summaries: true),
            SetupProgress(screenRecording: false, summaries: false),
        ] {
            lines.append(progress.readyLine)
            lines += progress.readyChecklist(order: [.claude]).flatMap { [$0.title, $0.detail] }
        }
        for page in SetupPage.allCases {
            lines.append(page.summary)
            #expect(page.summary.split(separator: " ").count <= 14, "\(page): \(page.summary)")
        }
        for line in lines {
            #expect(!line.isEmpty)
            #expect(!line.contains("\u{2014}") && !line.contains("\u{2013}"), "\(line)")
            #expect(line.unicodeScalars.allSatisfy { $0.isASCII || !$0.properties.isEmoji })
            let lowered = line.lowercased()
            for word in ["score", "better", "worse", "productive", "the user", "above"] {
                #expect(!lowered.contains(word), "\"\(line)\" says \(word)")
            }
        }
    }
}
