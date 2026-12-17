import Foundation
import Testing
@testable import WorklensCore

/// A5: a problem knows where it came from, so a repeat is one row with a count and a later
/// success clears it.
@Suite("Notice origins")
struct NoticeOriginTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2027-01-15 08:00 UTC.
    private let nine = Date(timeIntervalSince1970: 1_800_000_000)

    private func sweepFailed(at date: Date) -> Notice {
        Notice(
            kind: .problem, message: "Couldn't free disk space: macOS refused access to the folder",
            at: date, action: .tryAgain,
            menu: MenuLine(title: "Couldn't free disk space", subtitle: "macOS refused access to the folder"),
            origin: .sweep)
    }

    private func three() -> [Notice] {
        var log: [Notice] = []
        for hour in 0..<3 {
            log = NoticeStore.adding(sweepFailed(at: nine.addingTimeInterval(Double(hour) * 3600)), to: log, timeZone: utc)
        }
        return log
    }

    @Test("three failed sweeps are one row that says 3 times today")
    func repeatsMerge() {
        let log = three()
        #expect(log.count == 1)
        #expect(log[0].repeats == 3)
        let now = nine.addingTimeInterval(3 * 3600)
        #expect(log[0].timesToday(now: now, timeZone: utc) == 3)
        #expect(log[0].menuLine(now: now, timeZone: utc).title == "Couldn't free disk space \u{00B7} 3 times today")
        #expect(log[0].menuLine(now: now, timeZone: utc).subtitle == "macOS refused access to the folder")
    }

    @Test("the menu's row and Settings' sentence both carry the count")
    func countReachesTheSurfaces() {
        let now = nine.addingTimeInterval(3 * 3600)
        let state = MenuState(scheduler: .running, notices: three())
        let menu = MenuModel(state: state, now: now, timeZone: utc)
        #expect(menu.needs.first?.line.title == "Couldn't free disk space \u{00B7} 3 times today")
        let needs = SettingsStatus.needs(state: state, now: now, timeZone: utc)
        #expect(needs.first?.sentence.hasSuffix(", 3 times today") == true)
    }

    @Test("a repeat the next day starts counting again")
    func newDayStartsAgain() {
        var log = three()
        log = NoticeStore.adding(sweepFailed(at: nine.addingTimeInterval(24 * 3600)), to: log, timeZone: utc)
        #expect(log.count == 1)
        #expect(log[0].repeats == nil)
        // And a count from yesterday is not "today".
        let yesterday = three()[0]
        #expect(yesterday.timesToday(now: nine.addingTimeInterval(24 * 3600), timeZone: utc) == 1)
    }

    @Test("a later success clears the problem but keeps it in the log")
    func successClears() throws {
        let log = three()
        let cleared = try #require(NoticeStore.resolving(.sweep, in: log, at: nine.addingTimeInterval(4 * 3600)))
        #expect(cleared.count == 1)
        #expect(!cleared[0].isOpen)
        #expect(MenuModel.openProblems(cleared, now: nine.addingTimeInterval(4 * 3600)).isEmpty)
        #expect(NoticeStore.resolving(.sweep, in: cleared) == nil)
    }

    @Test("another origin, or none, is left alone")
    func otherOriginsStay() {
        let other = Notice(kind: .problem, message: "Couldn't delete old history: the database was busy", at: nine, origin: .retention)
        let plain = Notice(kind: .problem, message: "Could not relaunch", at: nine)
        var log = NoticeStore.adding(other, to: [], timeZone: utc)
        log = NoticeStore.adding(plain, to: log, timeZone: utc)
        log = NoticeStore.adding(sweepFailed(at: nine), to: log, timeZone: utc)
        log = NoticeStore.adding(Notice(kind: .problem, message: "Could not relaunch", at: nine), to: log, timeZone: utc)
        #expect(log.count == 4)
        #expect(NoticeStore.resolving(.sweep, in: log)?.filter(\.isOpen).count == 3)
    }

    @Test("a dismissed problem is not counted into the next one")
    func dismissedStartsFresh() {
        var log = three()
        log[0].dismissedAt = nine
        log = NoticeStore.adding(sweepFailed(at: nine.addingTimeInterval(3 * 3600)), to: log, timeZone: utc)
        #expect(log.count == 2)
        #expect(log[0].repeats == nil)
        #expect(log[0].isOpen)
    }

    @Test("each delete range is its own origin")
    func eraseRanges() {
        #expect(NoticeOrigin.erase("the last hour") != NoticeOrigin.erase("the last 10 minutes"))
    }

    @Test("an older log without origin or count still decodes, and a new one round-trips")
    func decoding() throws {
        let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"problem","message":"x","at":0}]"#
        let old = try JSONDecoder().decode([Notice].self, from: Data(json.utf8))
        #expect(old[0].origin == nil)
        #expect(old[0].repeats == nil)
        let data = try JSONEncoder().encode(three())
        let back = try JSONDecoder().decode([Notice].self, from: data)
        #expect(back[0].origin == .sweep)
        #expect(back[0].repeats == 3)
    }
}
