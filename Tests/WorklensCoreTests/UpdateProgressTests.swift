import Foundation
import Testing
@testable import WorklensCore

@Suite("Update progress, place and log (H5)")
struct UpdateProgressTests {
    @Test("the state line update.sh writes reads back as a stage")
    func parse() {
        #expect(UpdateProgress.parse("pulling\n") == UpdateProgress(stage: .pulling))
        #expect(UpdateProgress.parse("packages") == UpdateProgress(stage: .pulling))
        #expect(UpdateProgress.parse("compiling 62\n") == UpdateProgress(stage: .compiling, compilePercent: 62))
        #expect(UpdateProgress.parse("compiling") == UpdateProgress(stage: .compiling))
        #expect(UpdateProgress.parse("installing") == UpdateProgress(stage: .installing))
        #expect(UpdateProgress.parse("done") == UpdateProgress(stage: .done))
        #expect(UpdateProgress.parse("failed 1") == UpdateProgress(stage: .failed))
        // An empty or half-written file is no news, not a stage.
        #expect(UpdateProgress.parse("") == nil)
        #expect(UpdateProgress.parse("compil") == nil)
        // The compile's percentage stays inside its own range.
        #expect(UpdateProgress.parse("compiling 140")?.compilePercent == 99)
    }

    @Test("one meter for the whole update, never going backwards between stages")
    func overall() {
        let stages = [
            UpdateProgress(stage: .pulling),
            UpdateProgress(stage: .compiling, compilePercent: 0),
            UpdateProgress(stage: .compiling, compilePercent: 62),
            UpdateProgress(stage: .compiling, compilePercent: 99),
            UpdateProgress(stage: .installing),
            UpdateProgress(stage: .done),
        ]
        let percents = stages.map(\.overallPercent)
        #expect(percents == percents.sorted())
        #expect(percents.first! > 0 && percents.last == 100)
        #expect(UpdateProgress(stage: .compiling, compilePercent: 99).overallPercent < 85)
        #expect(stages.map(\.stepIndex) == [0, 1, 1, 1, 2, 2])
    }

    @Test("the menu row and the popover line say the stage and the percent")
    func lines() {
        let progress = UpdateProgress(stage: .compiling, compilePercent: 69)
        #expect(progress.menuLine(locale: Format.fixed) == "Updating · compiling 61%")
        #expect(progress.detailLine(locale: Format.fixed) == "Compiling · 61% · capture carries on")
        #expect(UpdateProgress(stage: .pulling).menuLine(locale: Format.fixed) == "Updating · pulling 5%")
    }

    @Test("the reading place survives the restart")
    func resume() {
        let places = [
            UpdateResume(place: .today, selection: .day("2026-12-16")),
            UpdateResume(place: .weeks, selection: .week("2026-12-14")),
            UpdateResume(settings: .general, place: .today, selection: .day("2026-12-16")),
            UpdateResume(place: .weeks),
        ]
        for place in places {
            #expect(UpdateResume.decode(place.encoded) == place)
        }
        #expect(UpdateResume(place: .today, selection: .day("2026-12-16")).encoded == "place=today;day=2026-12-16")
        #expect(UpdateResume.decode("") == nil)
        #expect(UpdateResume.decode("place=elsewhere") == nil)
        // A section this build no longer has lands on the reading page, not nowhere.
        #expect(UpdateResume.decode("place=today;settings=reports")?.settings == nil)
    }

    @Test("the failure sheet shows the last errors build-progress picked, not the whole log")
    func errorTail() {
        let log = """
            Daytrace update — 2026-12-16 14:02:11
            checkout: /Users/you/src

            ==> Building (release)
            Fetching packages
            ✓ Packages ready · 0:03
            Building Daytrace stopped after 1:10.

                The last errors:
                  Sources/Worklens/App/AppModel+Reader.swift:144:9: error: cannot find 'readerPlace' in scope

                The whole log: build/update-build.log
                What to try:   https://example.invalid#the-build-stopped-during-setup

            update failed (exit 1) — nothing else will be replaced
            """
        #expect(UpdateLog.errorTail(log)
            == "Sources/Worklens/App/AppModel+Reader.swift:144:9: error: cannot find 'readerPlace' in scope")
        // A step after the build failed: the end of the log, blank lines dropped.
        let late = "==> Signing\n\nerror: codesign failed\n\nupdate failed (exit 1) — nothing else will be replaced\n"
        #expect(UpdateLog.errorTail(late, maxLines: 2)
            == "error: codesign failed\nupdate failed (exit 1) — nothing else will be replaced")
    }
}
