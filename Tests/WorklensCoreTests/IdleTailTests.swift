import Foundation
import Testing
@testable import WorklensCore

private let utc = TimeZone(identifier: "UTC")!
private let t0 = Date(timeIntervalSince1970: 1_757_246_400)
private let xcode = "com.apple.dt.Xcode"
private let limit = Double(Config.defaults().captureIdleSeconds)
/// The last key press, ten minutes in.
private let lastInput = t0.addingTimeInterval(600)

/// Ten minutes of work, then nobody: ticks go on photographing the same screen every minute
/// until one of them, `phase` seconds off the last key press, finds the limit reached.
private func frames(phase: Double, isMeeting: Bool = false) -> [TimelineFrame] {
    var frames: [TimelineFrame] = []
    var at = t0.addingTimeInterval(phase)
    while true {
        let idle = at.timeIntervalSince(lastInput) >= limit
        frames.append(TimelineFrame(
            captureId: Identifiers.new(), at: at,
            appKey: idle ? nil : "xcode", taskKey: idle ? nil : "working", title: "xcode",
            summary: "Working.", bundleID: idle ? nil : xcode, isIdle: idle,
            isMeeting: isMeeting && !idle
        ))
        if idle { return frames }
        at += 60
    }
}

private func build(
    _ frames: [TimelineFrame], sessionEnd: Date? = lastInput
) -> [ActivityBlock] {
    BlockBuilder.build(
        frames: frames, gapTolerance: 180, tickInterval: 60, timeZone: utc,
        now: t0.addingTimeInterval(7200),
        sessions: [ForegroundSession(
            startAt: t0, endAt: sessionEnd, appBundleId: xcode, appName: "Xcode", isBlocked: false
        )]
    )
}

@Suite("A block ends at the last real use")
struct IdleTailTests {
    @Test("walking away ends the block at the last input, not when the limit was noticed",
          arguments: stride(from: 0.0, to: 60.0, by: 5.0).map { $0 })
    func endsAtTheLastInput(phase: Double) throws {
        let blocks = build(frames(phase: phase))
        let work = try #require(blocks.last { $0.appKey == "xcode" })
        #expect(work.endAt.timeIntervalSince(lastInput) == 0)
        let away = try #require(blocks.last { $0.appKey == BlockBuilder.idleKey })
        #expect(away.startAt == lastInput)
    }

    @Test("a meeting nobody types in keeps its time")
    func meetingIsNotCut() throws {
        let blocks = build(frames(phase: 0, isMeeting: true))
        let call = try #require(blocks.last { $0.taskKey == BlockBuilder.meetingTaskKey })
        #expect(call.endAt.timeIntervalSince(lastInput) == limit)
    }

    @Test("without a session that ended there, nothing is taken away",
          arguments: [nil, lastInput.addingTimeInterval(-3600)])
    func needsTheEvidence(sessionEnd: Date?) throws {
        let blocks = build(frames(phase: 0), sessionEnd: sessionEnd)
        let work = try #require(blocks.last { $0.appKey == "xcode" })
        #expect(work.endAt.timeIntervalSince(lastInput) == limit)
    }
}
