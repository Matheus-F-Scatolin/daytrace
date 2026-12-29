import Foundation
import Testing

@testable import WorklensCore

@Suite("Welcome window page motion (G5)")
struct SetupPageMotionTests {
    @Test("Continue pushes from the right, Back from the left, the same page not at all")
    func direction() {
        #expect(SetupPageMotion.direction(from: .privacy, to: .screenRecording) == 1)
        #expect(SetupPageMotion.direction(from: .privacy, to: .ready) == 1)
        #expect(SetupPageMotion.direction(from: .keys, to: .screenRecording) == -1)
        #expect(SetupPageMotion.direction(from: .ready, to: .privacy) == -1)
        #expect(SetupPageMotion.direction(from: .keys, to: .keys) == 0)
    }

    @Test("every move between neighbours is a push one way or the other")
    func neighbours() {
        for page in SetupPage.allCases {
            if let next = page.next {
                #expect(SetupPageMotion.direction(from: page, to: next) == 1)
                #expect(SetupPageMotion.direction(from: next, to: page) == -1)
            }
        }
    }

    @Test("pages behind are done, the one on screen is current, the rest are ahead")
    func dots() {
        let dots = SetupPage.allCases.map { SetupPageMotion.dot($0, current: .keys) }
        #expect(dots == [.done, .done, .current, .ahead, .ahead])
        #expect(SetupPageMotion.dot(.privacy, current: .privacy) == .current)
        let done = SetupPage.allCases.filter { SetupPageMotion.dot($0, current: .ready) == .done }
        #expect(done.count == SetupPage.count - 1)
    }

    @Test("the push is small and the heading leads by a beat, not a pause")
    func numbers() {
        #expect(SetupPageMotion.slide > 0 && SetupPageMotion.slide <= 32)
        #expect(SetupPageMotion.bodyLag > 0 && SetupPageMotion.bodyLag < 0.1)
        #expect(SetupPageMotion.currentDotStretch == 3)
    }
}
