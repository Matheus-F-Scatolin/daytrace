import AppKit
import Foundation
import IOKit.pwr_mgt

/// How long you have been away, when a call or a video needs no hands.
///
/// Input alone says you left a film after its first minutes and a meeting the moment you stopped
/// talking with your mouse. So once input has been quiet for a while, the Mac's own list of what
/// keeps it awake is read too, and a call or a video in front counts as being there. When it ends,
/// the time away starts there and not at the last key press.
struct PresenceClock {
    /// Under this there is nothing to ask: you touched the Mac a moment ago.
    static let quiet: TimeInterval = 30
    /// A video left running in an empty room looks the same as one being watched. This is the
    /// longest Daytrace believes it.
    static let longest: TimeInterval = 2 * 3600

    private var lastSeen = Date.distantPast

    mutating func idleSeconds(
        sinceInput: TimeInterval, now: Date, someoneIsThere: () -> Bool
    ) -> TimeInterval {
        guard sinceInput >= PresenceClock.quiet else { return sinceInput }
        if sinceInput < PresenceClock.longest, someoneIsThere() { lastSeen = now }
        return min(sinceInput, max(0, now.timeIntervalSince(lastSeen)))
    }
}

/// What is keeping the Mac awake, and which app is in front.
///
/// Read from `IOPMCopyAssertionsByProcess`, the list `pmset -g assertions` prints. It needs no
/// grant, opens no microphone or camera, and is compared and dropped: never stored, never logged.
struct PresenceSignals {
    struct Assertion: Equatable {
        var pid: pid_t
        var type: String
        var name: String
        /// Whose sound or video it is, when another process (`coreaudiod`) holds it for them.
        var onBehalfOf: pid_t?
    }

    var frontPid: pid_t?
    var frontBundleID: String?
    var assertions: [Assertion]
    /// The bundle of a running app, nil for a helper process.
    var bundleID: (pid_t) -> String?
    /// Whether a process is one of WebKit's helpers, which is where Safari's sound comes from.
    var isWebKitHelper: (pid_t) -> Bool

    /// Apps whose own sound means something is being watched. Chrome and Firefox are not here:
    /// they say so themselves while a video plays, and their sound alone may be only music.
    static let playerBundleIDs: Set<String> = [
        "com.apple.QuickTimePlayerX", "com.apple.TV", "org.videolan.vlc", "com.colliderli.iina",
        "com.apple.Safari",
    ]
    static let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    /// Chrome's name for an open call, in the browser and in every app built on it.
    static let webCallName = "WebRTC has active PeerConnections"
    static let soundPrefix = "com.apple.audio."

    var showsSomeoneThere: Bool {
        assertions.contains { assertion in
            // A call counts from behind another window: you listen while a document is in front.
            if assertion.name == PresenceSignals.webCallName { return true }
            let owner = assertion.onBehalfOf ?? assertion.pid
            let keepsDisplayOn = PresenceSignals.displayTypes.contains(assertion.type)
            let isSound = assertion.name.hasPrefix(PresenceSignals.soundPrefix)
            guard keepsDisplayOn || isSound else { return false }
            if let bundle = bundleID(owner), MeetingDetector.meetingBundleIDs.contains(bundle) {
                return true
            }
            let isFront = owner == frontPid
                || (frontBundleID == "com.apple.Safari" && isWebKitHelper(owner))
            guard isFront else { return false }
            return keepsDisplayOn
                || frontBundleID.map(PresenceSignals.playerBundleIDs.contains) ?? false
        }
    }

    @MainActor
    static func current() -> PresenceSignals {
        let front = NSWorkspace.shared.frontmostApplication
        return PresenceSignals(
            frontPid: front?.processIdentifier,
            frontBundleID: front?.bundleIdentifier,
            assertions: readAssertions(),
            bundleID: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier },
            isWebKitHelper: { pid in
                var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
                guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
                return String(cString: path).contains("/com.apple.WebKit.")
            }
        )
    }

    private static func readAssertions() -> [Assertion] {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess,
              let byProcess = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        return byProcess.flatMap { pid, held in
            held.map { entry in
                Assertion(
                    pid: pid.int32Value,
                    type: entry[kIOPMAssertionTypeKey] as? String ?? "",
                    name: entry[kIOPMAssertionNameKey] as? String ?? "",
                    onBehalfOf: (entry["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value
                )
            }
        }
    }
}
