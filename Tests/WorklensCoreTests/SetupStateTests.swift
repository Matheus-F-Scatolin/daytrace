import Foundation
import Testing

@testable import WorklensCore

private let now = Date(timeIntervalSince1970: 1_757_000_000)  // 2025-09-04T15:33:20Z

/// The Gemini-only install, which #232 made complete and the 2026-10-05 cut made the only one:
/// setup is complete, nothing is "remaining", and the menu says nothing about a missing step.
@Suite("Setup with one key (#232)")
struct GeminiOnlySetupTests {
    private var geminiOnly: SetupProgress {
        SetupProgress(
            screenRecording: true,
            summaries: true,
            onboardedAt: now
        )
    }

    @Test("setup is complete with the Gemini key alone")
    func complete() {
        #expect(geminiOnly.isComplete)
        #expect(geminiOnly.remaining.isEmpty)
        #expect(geminiOnly.done == SetupStep.allCases)
    }

    @Test("the menu says nothing about a missing step")
    func menuIsQuiet() {
        #expect(geminiOnly.menuLine == nil)
        let menu = MenuModel(
            state: MenuState(scheduler: .running, setup: geminiOnly), now: now
        )
        #expect(menu.setupLine == nil)
        #expect(menu.setupRow == nil)
    }

    /// The counter counts the three steps and stops there: a user who has granted Screen
    /// Recording and pasted a Gemini key is two thirds of the way through, not half.
    @Test("the counter counts three steps")
    func counter() {
        let midway = SetupProgress(screenRecording: true, summaries: true)
        #expect(midway.menuLine == "Finish setting up Daytrace (2 of 3)")
        #expect(midway.remaining == [.welcome])
    }
}

/// The four steps, as the window steps through them.
@Suite("The five welcome steps (G1)")
struct SetupPageOrderTests {
    @Test("welcome, Screen Recording, how Daytrace summarizes, your calendar, ready")
    func order() {
        #expect(SetupPage.allCases == [.privacy, .screenRecording, .keys, .calendar, .ready])
        #expect(SetupPage.count == 5)
        for page in SetupPage.allCases {
            #expect(!page.title.isEmpty)
            #expect(!page.summary.isEmpty)
            #expect(page.stepLine.contains("of 5"))
        }
    }

    /// G1: Screen Recording is the second screen, not the eleventh. Neither the appearance
    /// choice nor the tour is a page or a setup step any more; older stored pages degrade.
    @Test("Screen Recording is step two, and the old appearance and tour pages are gone")
    func screenRecordingIsSecond() {
        #expect(SetupPage.privacy.index == 1)
        #expect(SetupPage.privacy.title == "Welcome to Daytrace")
        #expect(SetupPage.screenRecording.index == 2)
        #expect(SetupPage.privacy.next == .screenRecording)
        #expect(SetupPage.screenRecording.previous == .privacy)
        #expect(SetupStep.allCases == [.screenRecording, .summaries, .welcome])
        for raw in ["privacy", "screenRecording", "keys", "calendar", "ready"] {
            #expect(SetupPage.stored(raw)?.rawValue == raw)
        }
        for gone in ["appearance", "tour", "optionalPermissions"] {
            #expect(SetupPage.stored(gone) == nil)
        }
        let started = SetupProgress(screenRecording: false, summaries: false)
        #expect(started.menuLine == "Finish setting up Daytrace (0 of 3)")
    }

    /// Walking forwards from the first page reaches the last, and no further.
    @Test("the pages are a path, not a graph")
    func walk() {
        var page = SetupPage.privacy
        var seen = [page]
        while let next = page.next {
            page = next
            seen.append(page)
        }
        #expect(seen == SetupPage.allCases)
        #expect(page == .ready)
        #expect(SetupPage.privacy.previous == nil)
    }
}
