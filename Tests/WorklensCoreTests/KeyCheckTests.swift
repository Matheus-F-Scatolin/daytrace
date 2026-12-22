import Foundation
import Testing
@testable import WorklensCore

/// Settings asks Google about a key before writing it: what each answer does.
@Suite("Key check before saving")
struct KeyCheckTests {
    private func check(_ verdict: KeyVerdict, _ status: Int?) -> KeyCheck {
        KeyCheck(AccountVerification(provider: .gemini, verdict: verdict, httpStatus: status))
    }

    @Test("a key the provider knows is saved")
    func accepted() {
        #expect(check(.accepted, 200) == .accepted)
    }

    @Test("a refused key says what to check, with no status code")
    func refused() {
        guard case let .refused(caption) = check(.rejected("no"), 403) else { return #expect(Bool(false)) }
        #expect(caption.text.hasPrefix("Gemini refused this key."))
        #expect(!caption.text.contains("403"))
        #expect(caption.level == .attention)
    }

    @Test("no answer says nothing was saved")
    func unreachable() {
        guard case let .unreachable(caption) = check(.unreachable("offline"), nil) else { return #expect(Bool(false)) }
        #expect(caption.text == "Couldn't reach Google. Nothing was saved.")
    }

    @Test("Google's 400 for a mistyped key is a refusal; a server error is not")
    func statuses() {
        #expect(KeyVerdict.answer(status: 200) == .accepted)
        #expect(KeyVerdict.answer(status: 429) == .accepted)
        for code in [400, 401, 403] {
            guard case .rejected = KeyVerdict.answer(status: code) else { #expect(Bool(false)); continue }
        }
        for code in [0, 500, 503] {
            guard case .unreachable = KeyVerdict.answer(status: code) else { #expect(Bool(false)); continue }
        }
    }
}

@Suite("Esc closes the newest open thing first")
struct EscapeLayersTests {
    @Test("newest first, and none left means the page closes")
    func order() {
        var layers = EscapeLayers()
        #expect(layers.top == nil)
        let first = UUID(), second = UUID()
        layers.opened(first)
        layers.opened(second)
        #expect(layers.top == second)
        layers.closed(second)
        #expect(layers.top == first)
        layers.closed(first)
        #expect(layers.top == nil)
    }

    @Test("opening one again brings it to the front, and closing a stranger changes nothing")
    func reopen() {
        var layers = EscapeLayers()
        let first = UUID(), second = UUID()
        layers.opened(first)
        layers.opened(second)
        layers.opened(first)
        layers.closed(UUID())
        #expect(layers.top == first)
    }
}
