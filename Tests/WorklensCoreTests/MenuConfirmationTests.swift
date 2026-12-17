import Foundation
import Testing
@testable import WorklensCore

@Suite("A1: confirmations reach the menu")
struct MenuConfirmationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("a capture that worked is a check row, just now")
    func doneIsACheck() throws {
        let notice = Notice(
            kind: .done, message: "Captured this screen.", at: now.addingTimeInterval(-3),
            menu: MenuLine(title: "Captured this screen"))
        let row = try #require(MenuConfirmation.pick([notice], now: now))
        #expect(row.glyph == .done)
        #expect(row.line.title == "Captured this screen \u{00B7} just now")
        #expect(row.noticeID == notice.id)
    }

    @Test("a skipped capture is an info row, in the menu's two lines")
    func infoIsInfo() throws {
        let skipped = "Not captured: the screen is locked."
        let notice = Notice(kind: .info, message: skipped, at: now, menu: MenuLine.splitting(skipped))
        let row = try #require(MenuConfirmation.pick([notice], now: now))
        #expect(row.glyph == .info)
        #expect(row.line.title == "Not captured \u{00B7} just now")
        #expect(row.line.subtitle == "The screen is locked")
    }

    @Test("it ages in steps of five seconds and leaves at a minute")
    func agesAndLeaves() throws {
        let notice = Notice(kind: .done, message: "Deleted.", at: now, menu: MenuLine(title: "Deleted 42 screenshots"))
        let at22 = try #require(MenuConfirmation.pick([notice], now: now.addingTimeInterval(22)))
        #expect(at22.line.title == "Deleted 42 screenshots \u{00B7} 20 s ago")
        let at59 = try #require(MenuConfirmation.pick([notice], now: now.addingTimeInterval(59)))
        #expect(at59.line.title.hasSuffix("55 s ago"))
        #expect(MenuConfirmation.pick([notice], now: now.addingTimeInterval(60)) == nil)
    }

    @Test("problems, dismissed notices and old news are never confirmations; the newest wins")
    func picksTheNewest() throws {
        let problem = Notice(kind: .problem, message: "Couldn't delete the last hour: busy", at: now)
        var dismissed = Notice(kind: .done, message: "Freed 1 GB", at: now, menu: MenuLine(title: "Freed 1 GB"))
        dismissed.dismissedAt = now
        let older = Notice(
            kind: .done, message: "Budget raised", at: now.addingTimeInterval(-30),
            menu: MenuLine(title: "Budget raised"))
        let newer = Notice(
            kind: .info, message: "Nothing new: same screen", at: now.addingTimeInterval(-5),
            menu: MenuLine(title: "Nothing new"))
        let stale = Notice(
            kind: .info, message: "Long ago", at: now.addingTimeInterval(-300), menu: MenuLine(title: "Long ago"))
        #expect(MenuConfirmation.pick([problem, dismissed, stale], now: now) == nil)
        let row = try #require(MenuConfirmation.pick([older, newer, problem], now: now))
        #expect(row.noticeID == newer.id)
    }

    @Test("a notice with no menu words of its own is never said on the menu")
    func onlyMenuWordings() throws {
        // The hotkey's record, a reload the file watcher did, an English-only Activity sentence:
        // none was written for a menu row, so none is split at its colon and put at the top.
        let hotkey = Notice(kind: .info, message: "Paused: Nothing is being captured until you resume.", at: now)
        let reload = Notice(kind: .info, message: "Configuration reloaded: capturing every 30 s", at: now)
        #expect(MenuConfirmation.pick([hotkey, reload], now: now) == nil)
        let older = Notice(
            kind: .done, message: "Captured this screen.", at: now.addingTimeInterval(-20),
            menu: MenuLine(title: "Captured this screen"))
        let row = try #require(MenuConfirmation.pick([older, hotkey], now: now))
        #expect(row.noticeID == older.id)
    }

    @Test("every written menu wording fits the forty-character title")
    func wordingsAreShort() {
        for title in ["Captured this screen", "Deleted 1,234 screenshots", "Budget raised to $12.50 for today", "Configuration reloaded", "Freed 12.3 GB"] {
            #expect(title.count <= MenuLine.titleLimit, "\(title)")
        }
    }
}

@Suite("A1, E9: the menu-bar icon's motion")
struct MenuBarMotionTests {
    @Test("a state change blends over 200 ms and lands on the new glyph")
    func crossfade() {
        let steps = MenuBarMotion.crossfadeSteps(reduceMotion: false)
        #expect(steps.count == MenuBarMotion.crossfadeFrames)
        #expect(steps.last == 1)
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
        #expect(abs(MenuBarMotion.crossfadeInterval * Double(steps.count) - 0.2) < 0.0001)
    }

    @Test("the shutter opens the dot to its peak and closes it back")
    func shutter() throws {
        let scales = MenuBarMotion.shutterScales(reduceMotion: false)
        #expect(scales.count == MenuBarMotion.shutterFrames)
        let peak = try #require(scales.max())
        #expect(peak > 2 && peak <= MenuBarMotion.shutterPeak)
        #expect(scales.last == 1)
        #expect(scales.allSatisfy { $0 >= 1 })
    }

    @Test("under Reduce Motion nothing moves: a swap, and no blink")
    func reduceMotion() {
        #expect(MenuBarMotion.crossfadeSteps(reduceMotion: true) == [1])
        #expect(MenuBarMotion.shutterScales(reduceMotion: true).isEmpty)
    }
}
