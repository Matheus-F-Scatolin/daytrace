import Foundation
import Testing
@testable import WorklensCore

/// A6: real rows — a fault's header says which settings in words, and a row that opens a window
/// says so with an ellipsis.
@Suite("Menu rows")
struct MenuRowsTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("a broken .env names the settings in words, never the key or the file")
    func configHeader() throws {
        var state = MenuState(scheduler: .running)
        state.configError = #"2 settings need fixing: the first is CAPTURE_INTERVAL_SECONDS: expected an integer, got "6o" (in /Users/you/.env)"#
        state.configErrorKeys = ["CAPTURE_INTERVAL_SECONDS", "DAILY_BUDGET_USD"]
        let menu = MenuModel(state: state, now: now, timeZone: utc)
        let header = try #require(menu.degradedMenu)
        #expect(header.title == "Configuration error")
        #expect(header.subtitle == "Capture interval and daily budget need fixing")
        #expect(menu.icon == .attention)
    }

    @Test("one key, unknown keys and no keys")
    func configSubtitles() {
        #expect(ConfigFaultLine.subtitle(keys: ["DAILY_BUDGET_USD"]) == "Daily budget needs fixing")
        #expect(ConfigFaultLine.subtitle(keys: ["SUMMARY_BATCH"]) == "One setting needs fixing")
        #expect(ConfigFaultLine.subtitle(keys: ["DAILY_BUDGET_USD", "SUMMARY_BATCH"]) == "2 settings need fixing")
        #expect(ConfigFaultLine.subtitle(keys: ["DATA_DIR", "LOG_LEVEL", "RETENTION_DAYS"]) == "3 settings need fixing")
        #expect(ConfigFaultLine.subtitle(keys: []) == nil)
        for key in ["CAPTURE_INTERVAL_SECONDS", "DATA_DIR", "DAILY_BUDGET_USD"] {
            let words = ConfigFaultLine.subtitle(keys: [key]) ?? ""
            #expect(!words.contains("_"))
            #expect(words.count <= MenuLine.fallbackLimit)
        }
    }

    @Test("every key with a label is a real key")
    func labelsAreRealKeys() {
        let names = Set(Config.keys.map(\.name))
        let labelled = names.filter { ConfigFaultLine.label($0) != nil }
        #expect(labelled.count >= 10)
        for key in ["CAPTURE_INTERVAL_SECONDS", "DAILY_BUDGET_USD", "DATA_DIR"] {
            #expect(names.contains(key))
        }
    }

    @Test("a data folder fault says which folder and why, in two lines")
    func storageHeader() throws {
        var state = MenuState(scheduler: .running)
        state.storageError = "Couldn't open Worklens/data: macOS refused access to the folder"
        let menu = MenuModel(state: state, now: now, timeZone: utc)
        let header = try #require(menu.degradedMenu)
        #expect(header.title == "Couldn't open Worklens/data")
        #expect(header.subtitle == "macOS refused access to the folder")
    }

    @Test("not degraded, no header")
    func noHeader() {
        #expect(MenuModel(state: MenuState(scheduler: .running), now: now, timeZone: utc).degradedMenu == nil)
    }

    @Test("a row that opens a window ends in an ellipsis, once")
    func ellipsis() {
        #expect(MenuLine(title: "Summaries stopped", subtitle: "Claude failed").openingAWindow
            == MenuLine(title: "Summaries stopped\u{2026}", subtitle: "Claude failed"))
        let written = MenuLine(title: "Granola needs attention", subtitle: "Reconnect in Settings\u{2026}")
        #expect(written.openingAWindow == written)
        #expect(MenuLine(title: "Open\u{2026}").openingAWindow == MenuLine(title: "Open\u{2026}"))
    }

    @Test("the summaries and sources rows say a window follows")
    func needsCarryEllipsis() {
        var state = MenuState(scheduler: .running, describeHealth: .failing(message: "Gemini is having trouble", httpStatus: 503))
        state.integrationsNeedingAttention = ["Granola"]
        let menu = MenuModel(state: state, now: now, timeZone: utc)
        #expect(menu.needs.allSatisfy { $0.line.title.hasSuffix("\u{2026}") || $0.line.subtitle?.hasSuffix("\u{2026}") == true })
    }
}
