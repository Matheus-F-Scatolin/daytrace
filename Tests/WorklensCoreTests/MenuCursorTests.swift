import Foundation
import Testing

@testable import WorklensCore

@Suite("A Settings floating menu's highlight and asides (C2a)")
struct MenuCursorTests {
    @Test("clicked open, nothing is highlighted; opened by a key, the choice in force is")
    func opening() {
        #expect(MenuCursor(count: 5, chosen: 2, showing: false).highlighted == nil)
        #expect(MenuCursor(count: 5, chosen: 2, showing: true).highlighted == 2)
        #expect(MenuCursor(count: 5, chosen: nil, showing: true).highlighted == 0)
        #expect(MenuCursor(count: 0, chosen: nil, showing: true).highlighted == nil)
    }

    @Test("the first arrow press shows the highlight where it stands, the next ones move it")
    func arrows() {
        var cursor = MenuCursor(count: 5, chosen: 2, showing: false)
        cursor.move(by: 1)
        #expect(cursor.highlighted == 2)
        cursor.move(by: 1)
        #expect(cursor.highlighted == 3)
        cursor.move(by: -1)
        cursor.move(by: -1)
        #expect(cursor.highlighted == 1)
    }

    @Test("arrows stop at the ends; Home and End jump to them")
    func ends() {
        var cursor = MenuCursor(count: 3, chosen: 0, showing: true)
        cursor.move(by: -1)
        #expect(cursor.highlighted == 0)
        cursor.moveToEnd()
        #expect(cursor.highlighted == 2)
        cursor.move(by: 1)
        #expect(cursor.highlighted == 2)
        cursor.moveToStart()
        #expect(cursor.highlighted == 0)
    }

    @Test("the pointer moves the highlight, and leaving hides it but keeps the row for the keys")
    func pointer() {
        var cursor = MenuCursor(count: 4, chosen: 0, showing: false)
        cursor.hover(3)
        #expect(cursor.highlighted == 3)
        cursor.hover(nil)
        #expect(cursor.highlighted == nil)
        cursor.move(by: 1)
        #expect(cursor.highlighted == 3)
        cursor.hover(9)
        #expect(cursor.highlighted == nil)
    }

    @Test("Return picks the highlighted row, or the choice in force when nothing is highlighted")
    func returnKey() {
        var cursor = MenuCursor(count: 4, chosen: 1, showing: false)
        #expect(cursor.target(chosen: 1) == 1)
        #expect(cursor.target(chosen: nil) == nil)
        cursor.hover(3)
        #expect(cursor.target(chosen: 1) == 3)
    }

    @Test("a capture interval reads as screenshots an hour")
    func perHour() {
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 15) == "240 an hour")
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 60) == "60 an hour")
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 600) == "6 an hour")
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 45) == "80 an hour")
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 7) == "514 an hour")
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 3600) == nil)
        #expect(MenuAside.screenshotsAnHour(intervalSeconds: 0) == nil)
    }

    @Test("every language Settings offers has a sample line, in its own language")
    func samples() {
        for code in ["en", "pt-BR", "es", "fr", "de", "it"] {
            #expect(MenuAside.languageSample(code) != nil, "\(code)")
        }
        #expect(MenuAside.languageSample("pt-BR") != MenuAside.languageSample("en"))
        #expect(MenuAside.languageSample("en-GB") == MenuAside.languageSample("en"))
        #expect(MenuAside.languageSample("ja") == nil)
    }

    @Test("the menu opens and closes quicker than a page, and closes quicker than it opens")
    func motion() {
        #expect(MotionToken.menuClose < MotionToken.menuOpen)
        #expect(MotionToken.menuOpen < 0.3)
        #expect(MotionToken.menuGlide < 0.32)
        #expect(MotionToken.menuSlide <= 8)
    }

    @Test("a long menu stops at its maximum height and opens on the choice in force (A13)")
    func longMenu() {
        #expect(MenuFit.height(wanted: 190, screen: 1000) == 190)
        #expect(MenuFit.height(wanted: 1200, screen: 1000) == MenuFit.maximumHeight)
        #expect(MenuFit.height(wanted: 1200, screen: 300) == 260)
        func opening(_ top: Double?) -> Double {
            MenuFit.opening(top: top, rowHeight: 30, viewport: 350, content: 1200)
        }
        #expect(opening(nil) == 0)
        #expect(opening(24) == 0)
        #expect(opening(600) == 440)
        #expect(opening(1170) == 850)
    }

    @Test("a pointer the menu opened under counts for nothing until it moves (A13)")
    func restingPointer() {
        var pointer = RestingPointer(x: 100, y: 100)
        let answers = [(100.0, 100.0), (100.5, 100), (100, 103), (100, 100)].map { pointer.isMoving(x: $0.0, y: $0.1) }
        #expect(answers == [false, false, true, true])
    }
}
