import Foundation
import Testing
@testable import WorklensCore

@Suite("E9: the pause hotkey answers with a HUD")
struct HotkeyAnswerTests {
    @Test("one word for each state")
    func words() {
        #expect(NotificationCopy.hotkeyWord(paused: true) == "Paused")
        #expect(NotificationCopy.hotkeyWord(paused: false) == "Capturing")
    }

    @Test("the HUD never says Capturing when Screen Recording is missing")
    func hudIsTrue() {
        #expect(NotificationCopy.hotkeyHUD(paused: true, screenRecording: .denied) == (.paused, "Paused until you resume"))
        #expect(NotificationCopy.hotkeyHUD(paused: false, screenRecording: .granted) == (.capturing, "Capturing"))
        #expect(NotificationCopy.hotkeyHUD(paused: false, screenRecording: .denied) == (.warning, "Not capturing"))
    }

    @Test("a banner only when the press resumed capture with Screen Recording missing")
    func bannerOnlyWhenItNeedsExplaining() {
        #expect(NotificationCopy.hotkeyPostsBanner(resumed: true, screenRecording: .denied))
        #expect(!NotificationCopy.hotkeyPostsBanner(resumed: true, screenRecording: .granted))
        #expect(!NotificationCopy.hotkeyPostsBanner(resumed: true, screenRecording: .unknown))
        #expect(!NotificationCopy.hotkeyPostsBanner(resumed: false, screenRecording: .denied))
        #expect(!NotificationCopy.hotkeyPostsBanner(resumed: false, screenRecording: .granted))
    }

    @Test("a taken shortcut points at Settings → General, where the hotkeys live")
    func takenNamesGeneral() {
        for opening in [true, false] {
            let line = NotificationCopy.hotkeyTaken("⌥⇧P", opening: opening)
            #expect(line.contains("Settings → General"))
            #expect(!line.contains("Privacy"))
            #expect(line.contains("⌥⇧P"))
        }
    }

    @Test("the HUD springs from 0.92, holds about a second and fades in 300 ms")
    func hudTiming() {
        #expect(MenuBarMotion.hudEnterScale == 0.92)
        #expect(MenuBarMotion.hudHold == 1.1)
        #expect(MenuBarMotion.hudReadHold == 1.8)
        #expect(MenuBarMotion.hudFadeOut == 0.3)
    }
}
