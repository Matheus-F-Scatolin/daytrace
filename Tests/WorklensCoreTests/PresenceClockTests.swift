import Foundation
import Testing
@testable import WorklensCore

private let t0 = Date(timeIntervalSince1970: 1_757_246_400)

@Suite("Being there without touching the Mac")
struct PresenceClockTests {
    @Test("a video keeps you there, and the time away starts when it ends")
    func videoThenNobody() {
        var clock = PresenceClock()
        // The last key press is at t0; the video runs for 40 minutes, polled every 30 s.
        var idle: TimeInterval = 0
        for second in stride(from: 30.0, through: 2700, by: 30) {
            idle = clock.idleSeconds(
                sinceInput: second, now: t0.addingTimeInterval(second),
                someoneIsThere: { second <= 2400 }
            )
            if second <= 2400 { #expect(idle == 0) }
        }
        #expect(idle == 300)
    }

    @Test("a video left running stops counting after two hours")
    func forgottenVideo() {
        var clock = PresenceClock()
        var idle: TimeInterval = 0
        for second in stride(from: 30.0, through: 7500, by: 30) {
            idle = clock.idleSeconds(
                sinceInput: second, now: t0.addingTimeInterval(second), someoneIsThere: { true }
            )
        }
        #expect(idle == 330)
    }

    @Test("with nothing playing it is the time since the last input, and typing asks nothing")
    func plainIdle() {
        var clock = PresenceClock()
        #expect(clock.idleSeconds(sinceInput: 400, now: t0, someoneIsThere: { false }) == 400)
        #expect(clock.idleSeconds(sinceInput: 5, now: t0, someoneIsThere: {
            Issue.record("asked while the person was typing")
            return true
        }) == 5)
    }

    /// The names and types are what real apps held on 2026-12-29.
    @Test("a call or a video counts; music, a keep-awake app and an agent do not", arguments: [
        ("a video in the Chrome in front", "com.google.Chrome",
         PresenceSignals.Assertion(pid: 10, type: "NoDisplaySleepAssertion", name: "Video Wake Lock"), true),
        ("the same video behind an editor", "com.apple.dt.Xcode",
         .init(pid: 20, type: "NoDisplaySleepAssertion", name: "Video Wake Lock"), false),
        ("a call in Chrome behind an editor", "com.apple.dt.Xcode",
         .init(pid: 20, type: "NoIdleSleepAssertion", name: "WebRTC has active PeerConnections"), true),
        ("sound from the QuickTime in front", "com.apple.QuickTimePlayerX", sound(for: 10), true),
        ("sound from Safari's helper", "com.apple.Safari", sound(for: 40), true),
        ("music from the Spotify in front", "com.spotify.client", sound(for: 10), false),
        ("a Zoom call behind an editor", "com.apple.dt.Xcode", sound(for: 30), true),
        ("a keep-awake app", "com.google.Chrome",
         .init(pid: 20, type: "PreventUserIdleDisplaySleep", name: "Amphetamine"), false),
        ("an agent working in the front app", "com.anthropic.claudefordesktop",
         .init(pid: 10, type: "NoIdleSleepAssertion", name: "Electron"), false),
    ])
    func signals(
        _ label: String, front: String, assertion: PresenceSignals.Assertion, expected: Bool
    ) {
        let signals = PresenceSignals(
            frontPid: 10, frontBundleID: front, assertions: [assertion],
            bundleID: { $0 == 30 ? "us.zoom.xos" : nil }, isWebKitHelper: { $0 == 40 }
        )
        #expect(signals.showsSomeoneThere == expected, "\(label)")
    }
}

private func sound(for pid: pid_t) -> PresenceSignals.Assertion {
    .init(
        pid: 5, type: "PreventUserIdleSystemSleep",
        name: "com.apple.audio.BuiltInSpeakerDevice.context.preventuseridlesleep", onBehalfOf: pid
    )
}
