import Foundation
import Testing

@testable import WorklensCore

/// F5: the shortcut recorder draws keycaps, and refuses a clash before anything is saved.
@Suite("Shortcut recorder (F5)")
struct HotkeyRecordingTests {
    @Test("keycaps: modifiers in macOS order, then the key, whatever order they were held in")
    func caps() {
        #expect(HotkeyRecording.caps([.shift, .option], key: "P") == ["⌥", "⇧", "P"])
        #expect(HotkeyRecording.caps([.command, .control, .shift, .option], key: "D") == ["⌃", "⌥", "⇧", "⌘", "D"])
        #expect(HotkeyRecording.caps([], key: "F5") == ["F5"])
    }

    @Test("a bare key is refused before any clash is looked at")
    func bareKey() {
        #expect(HotkeyRecording.refusal(for: .pause, hasModifier: false, sameAsOther: true) == .noModifier)
        #expect(HotkeyRecording.refusal(for: .open, hasModifier: false, sameAsOther: false) == .noModifier)
    }

    @Test("the other Daytrace shortcut's combination is refused, naming what that one does")
    func ownClash() {
        #expect(HotkeyRecording.refusal(for: .pause, hasModifier: true, sameAsOther: true) == .ownShortcut(.open))
        #expect(HotkeyRecording.refusal(for: .open, hasModifier: true, sameAsOther: true) == .ownShortcut(.pause))
        #expect(HotkeyRecording.refusal(for: .pause, hasModifier: true, sameAsOther: false) == nil)
    }

    @Test("every note says why and which combination stays")
    func notes() {
        #expect(
            HotkeyRecording.note(.ownShortcut(.open), attempted: "⌥⇧W", kept: "⌥⇧P")
                == "⌥⇧W already opens Daytrace. Pick another; ⌥⇧P stays."
        )
        #expect(
            HotkeyRecording.note(.ownShortcut(.pause), attempted: "⌥⇧P", kept: "⌥⇧W")
                == "⌥⇧P already pauses and resumes Daytrace. Pick another; ⌥⇧W stays."
        )
        #expect(
            HotkeyRecording.note(.anotherApp, attempted: "⌘⇧4", kept: "⌥⇧P")
                == "Another app already uses ⌘⇧4. Pick another; ⌥⇧P stays."
        )
        #expect(HotkeyRecording.note(.anotherApp, attempted: "⌘⇧4", kept: nil) == "Another app already uses ⌘⇧4. Pick another.")
        #expect(HotkeyRecording.note(.noModifier, attempted: "P", kept: "⌥⇧P").hasPrefix("Add ⌃, ⌥, ⇧ or ⌘"))
    }

    @Test("Reset shows only once the binding differs from the default")
    func reset() {
        #expect(!HotkeyRecording.showsReset(stored: false, storedIsDefault: false))
        #expect(!HotkeyRecording.showsReset(stored: true, storedIsDefault: true))
        #expect(HotkeyRecording.showsReset(stored: true, storedIsDefault: false))
    }

    @Test("the recorder's words are written in the second person, with no internal names")
    func words() {
        for text in [HotkeyRecording.unsetValue, HotkeyRecording.clickToSet, HotkeyRecording.listening, HotkeyRecording.accessibilityHelp] {
            #expect(!text.isEmpty)
            #expect(!text.contains("_"))
        }
    }
}
