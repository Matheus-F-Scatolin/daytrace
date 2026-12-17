import Foundation
import Testing

@testable import WorklensCore

/// F6: one pill and one set of words for the same fact everywhere.
@Suite("Status vocabulary (F6)")
struct StatusVocabularyTests {
    @Test("each tone has its own glyph: ✓ ok, ○ off, ● needs you")
    func glyphs() {
        #expect(StatusTone.ok.glyph == "\u{2713}")
        #expect(StatusTone.off.glyph == "\u{25CB}")
        #expect(StatusTone.need.glyph == "\u{25CF}")
        #expect(Set(StatusTone.allCases.map(\.glyph)).count == StatusTone.allCases.count)
    }

    @Test("a level decided elsewhere maps onto the three tones")
    func levels() {
        #expect(StatusTone(.ok) == .ok)
        #expect(StatusTone(.attention) == .need)
        #expect(StatusTone(.problem) == .need)
        #expect(StatusTone(.neutral) == .off)
        #expect(StatusTone(.muted) == .off)
    }

    @Test("permissions say Allowed / Off / Needs a yes")
    func permissionWords() {
        #expect(StatusWord.permission(granted: true, required: true) == .allowed)
        #expect(StatusWord.permission(granted: true, required: false) == .allowed)
        #expect(StatusWord.permission(granted: false, required: true) == .needsAYes)
        #expect(StatusWord.permission(granted: false, required: false) == .off)
        #expect([StatusWord.allowed, .off, .needsAYes].map(\.text) == ["Allowed", "Off", "Needs a yes"])
        #expect([StatusWord.allowed, .off, .needsAYes].map(\.tone) == [.ok, .off, .need])
    }

    @Test("accounts say Connected / Not connected / Needs reconnecting")
    func accountWords() {
        #expect(StatusWord.account(connected: true) == .connected)
        #expect(StatusWord.account(connected: true, lapsed: true) == .connected)
        #expect(StatusWord.account(connected: false) == .notConnected)
        #expect(StatusWord.account(connected: false, lapsed: true) == .needsReconnecting)
        #expect([StatusWord.connected, .notConnected, .needsReconnecting].map(\.text)
            == ["Connected", "Not connected", "Needs reconnecting"])
        #expect([StatusWord.connected, .notConnected, .needsReconnecting].map(\.tone) == [.ok, .off, .need])
    }

    @Test("a glyph the caller typed is dropped, so the pill draws one, not two")
    func displayText() {
        #expect(StatusTone.displayText("\u{2713} Allowed") == "Allowed")
        #expect(StatusTone.displayText("\u{2713}Allowed") == "Allowed")
        #expect(StatusTone.displayText("\u{25CF} Needs a yes") == "Needs a yes")
        #expect(StatusTone.displayText("Allowed") == "Allowed")
        #expect(StatusTone.displayText("Safari \u{2713}") == "Safari \u{2713}")
        #expect(StatusTone.displayText("\u{2713}") == "\u{2713}")
        #expect(StatusTone.displayText("") == "")
    }

    @Test("VoiceOver hears the subject before the status")
    func spoken() {
        #expect(StatusTone.spokenLabel(subject: "Screen Recording", text: "\u{2713} Allowed") == "Screen Recording: Allowed")
        #expect(StatusTone.spokenLabel(subject: nil, text: "Connected") == "Connected")
        #expect(StatusTone.spokenLabel(subject: "", text: "Off") == "Off")
    }
}
