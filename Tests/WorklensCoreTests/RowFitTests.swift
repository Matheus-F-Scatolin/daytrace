import Testing
@testable import WorklensCore

@Suite("Row fit")
struct RowFitTests {
    @Test("A lapsed sign-in's controls leave no readable text, so they move under it")
    func lapsedSignIn() {
        // The Claude row in Settings → Connections: 640 pt, the grip and glyph, and about 500 pt
        // of pill, copy button, Learn more… and Disconnect.
        #expect(!RowFit.sitsBeside(room: 640, inset: 76, text: 330, controls: 500, spacing: 20))
    }

    @Test("A switch stays beside a long description")
    func ordinaryRow() {
        #expect(RowFit.sitsBeside(room: 640, inset: 0, text: 900, controls: 40, spacing: 20))
    }

    @Test("Text shorter than the minimum only needs its own width")
    func shortText() {
        #expect(RowFit.sitsBeside(room: 400, inset: 0, text: 80, controls: 300, spacing: 20))
        #expect(!RowFit.sitsBeside(room: 400, inset: 0, text: 81, controls: 300, spacing: 20))
    }

    @Test("Long text needs exactly the minimum")
    func boundary() {
        #expect(RowFit.sitsBeside(room: 560, inset: 0, text: 900, controls: 300, spacing: 20, minimum: 240))
        #expect(!RowFit.sitsBeside(room: 559, inset: 0, text: 900, controls: 300, spacing: 20, minimum: 240))
    }

    @Test("A row without controls never splits")
    func noControls() {
        #expect(RowFit.sitsBeside(room: 100, inset: 42, text: 900, controls: 0, spacing: 20))
    }
}
