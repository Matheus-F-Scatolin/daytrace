import Foundation

/// The welcome window's Screen Recording page as one button that walks you through (G2).
///
/// Before, the page showed four equal buttons (Ask macOS, Open System Settings, Relaunch,
/// Re-check) and left the order to you, and its badge stayed "Not granted" whatever you
/// re-checked. The catch behind that is macOS's, not ours: a new Screen Recording answer reaches
/// only a process that starts afterwards (#117), so the running app mostly cannot see the grant
/// it just got. The flow therefore moves on when you come back from System Settings, not on a
/// grant it may never see:
///
/// ```
/// idle ──Allow──▶ waiting ──back in Daytrace──▶ countdown(3) ─▶ … ─▶ relaunch
///                  ▲ │                              │ │
///                  └─┼─ I haven't turned it on yet ─┘ │ the relaunch did not happen
///                    │                                ▼
///                    │                             paused ──Relaunch to finish──▶ relaunch
///                    └── a grant this process can see ──▶ granted
/// ```
///
/// A grant the process does see (preflight updates on some macOS versions, and the relaunched
/// copy always sees it) goes straight to `granted` from any phase. The relaunch itself comes
/// back on this page (`SetupGate`, #246), where the flow starts at `granted` or, if the answer
/// was no, at `idle` with the resume line saying it is still off.
public struct ScreenRecordingFlow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing asked yet on this page.
        case idle
        /// macOS was asked and System Settings is open; the button waits for you to come back.
        case waiting
        /// You came back: Daytrace relaunches when this reaches zero, or when you press it.
        case countdown(Int)
        /// The relaunch did not happen, or this copy cannot relaunch itself.
        case paused
        /// This process can see the grant.
        case granted
    }

    /// Seconds between coming back and the relaunch.
    public static let countdownSeconds = 3

    public private(set) var phase: Phase
    /// False for `swift run Worklens`, which has no bundle to reopen: the flow pauses instead of
    /// counting down, and says to quit and open it again.
    public let canRelaunch: Bool

    public init(granted: Bool, canRelaunch: Bool) {
        self.phase = granted ? .granted : .idle
        self.canRelaunch = canRelaunch
    }

    /// The primary button: ask macOS, which opens System Settings when it says no.
    public mutating func allow() {
        guard phase == .idle else { return }
        phase = .waiting
    }

    /// Open System Settings, beside the hint or under Trouble?: from anywhere but granted, the flow waits
    /// for you to come back again.
    public mutating func openedSettings() {
        guard phase != .granted else { return }
        phase = .waiting
    }

    /// Daytrace is the active app again. Only a flow that sent you to System Settings moves:
    /// coming back with a grant this process can see finishes it, and otherwise it counts down
    /// to the relaunch that picks the grant up.
    public mutating func cameBack(granted: Bool) {
        guard phase == .waiting else { return }
        if granted {
            phase = .granted
        } else {
            phase = canRelaunch ? .countdown(Self.countdownSeconds) : .paused
        }
    }

    /// One second of the countdown has passed. True when it has run out and Daytrace should
    /// relaunch now; the phase stays at `countdown(1)` so the button does not change under you.
    public mutating func tick() -> Bool {
        guard case .countdown(let left) = phase else { return false }
        if left <= 1 { return true }
        phase = .countdown(left - 1)
        return false
    }

    /// "I haven't turned it on yet": back to waiting, with no relaunch. Restarting would only
    /// come back on this page still off; coming back from System Settings counts down again.
    public mutating func notYet() {
        guard case .countdown = phase else { return }
        phase = .waiting
    }

    /// The countdown ran out, or you pressed it, and this process is still here: hold on
    /// "Relaunch to finish" rather than count down again.
    public mutating func relaunchDidNotHappen() {
        guard case .countdown = phase else { return }
        phase = .paused
    }

    /// The live permission state changed. A grant finishes the flow from any phase; a grant
    /// that went away (revoked in System Settings while the page is open) starts it over.
    public mutating func permissionChanged(granted: Bool) {
        if granted {
            phase = .granted
        } else if phase == .granted {
            phase = .idle
        }
    }

    // MARK: What the page draws

    /// Whether pressing the primary button relaunches Daytrace.
    public var buttonRelaunches: Bool {
        switch phase {
        case .countdown: true
        case .paused: canRelaunch
        case .idle, .waiting, .granted: false
        }
    }

    /// Whether the primary button can be pressed at all.
    public var buttonEnabled: Bool {
        switch phase {
        case .idle, .countdown: true
        case .paused: canRelaunch
        case .waiting, .granted: false
        }
    }

    /// The primary button's words, or nil once granted, where a banner replaces it.
    public var buttonTitle: String? {
        switch phase {
        case .idle: L10n.string("Allow Screen Recording")
        case .waiting: L10n.string("Waiting for you in System Settings\u{2026}")
        case .countdown(let left): L10n.format("Relaunching in %lld\u{2026}", left)
        case .paused: L10n.string("Relaunch to finish")
        case .granted: nil
        }
    }

    /// The one line under the button.
    public var hint: String {
        switch phase {
        case .idle:
            return L10n.string("macOS asks you next, then Daytrace relaunches once to pick it up.")
        case .waiting:
            return L10n.string("Turn Daytrace on in the list, then come back here.")
        case .countdown:
            return L10n.string("Daytrace comes back on this page.")
        case .paused:
            return canRelaunch
                ? L10n.string("Daytrace comes back on this page.")
                : L10n.string("Quit Daytrace and open it again to finish.")
        case .granted:
            return L10n.string("Daytrace can see the window you are in.")
        }
    }

    /// Whether the countdown's "I haven't turned it on yet" link shows.
    public var offersNotYet: Bool {
        if case .countdown = phase { return true }
        return false
    }

    /// The banner's heading once granted.
    public static let grantedTitle = L10n.string("Screen Recording is on.")
    /// The header row's line under "Screen Recording".
    public static let whatItSees = L10n.string("The window you are in, about once a minute.")
    /// The disclosure that holds the two ways round a stuck flow.
    public static let trouble = L10n.string("Trouble?")
}
