import Foundation

/// The seven named motions every view picks from (D1), as numbers a test can hold to the owner's
/// rule: restrained springs with very little overshoot, a press that only ever shrinks, and a
/// short crossfade in place of every motion under Reduce Motion.
///
/// `Theme.Motion` (Worklens) turns each one into a SwiftUI `Animation`; this file owns the values
/// so they are not hand-typed again at the call sites.
public enum MotionToken: String, CaseIterable, Sendable {
    /// A tint or a wash settling under the pointer.
    case hover
    /// A button, a switch knob or a rail icon dipping while held and settling back.
    case press
    /// A highlight moving to the chosen item: the rail, a list, a segmented control.
    case select
    /// Something opening or closing in place: a disclosure, a row.
    case layout
    /// Something small arriving: a toast, a check.
    case lift
    /// A figure or a meter changing value.
    case number
    /// A page or a sheet arriving.
    case entrance

    public var curve: MotionCurve {
        switch self {
        case .hover: return .easeOut(duration: 0.12)
        case .press: return .spring(response: 0.22, dampingFraction: 0.9)
        case .select: return .spring(response: 0.32, dampingFraction: 0.85)
        case .layout: return .spring(response: 0.36, dampingFraction: 1)
        case .lift: return .spring(response: 0.30, dampingFraction: 0.85)
        case .number: return .easeOut(duration: 0.35)
        case .entrance: return .spring(response: 0.40, dampingFraction: 1)
        }
    }

    /// What every motion collapses to under Reduce Motion: a crossfade this long, in seconds.
    public static let reducedDuration = 0.15

    /// How far a held button or switch shrinks. Never above 1: nothing grows past its own frame.
    public static let pressScale = 0.97
    /// A rail icon is small, so it dips a little further.
    public static let railPressScale = 0.92
    /// A ‹ › chevron, the smallest target of all.
    public static let chevronPressScale = 0.9

    /// How far, in points, the title slides toward a chevron pressed at the end of the list
    /// before it springs back: the answer to "there is nothing further this way".
    public static let boundaryNudge = 7.0

    /// A hover wash fades in this fast, in seconds (D3): the pointer is answered at once…
    public static let washIn = 0.10
    /// …and fades out a little slower, so sweeping across a list leaves a soft trail, not flicker.
    public static let washOut = 0.18
    /// How far the rail's hover label slides in from its icon, in points (D3).
    public static let railLabelSlide = 5.0

    /// A status pill changing state (F6): its fill and words cross-fade this long, in seconds…
    public static let statusCrossfade = 0.22
    /// …and its new glyph scales in from this fraction of its size, on the `lift` spring.
    public static let statusGlyphFrom = 0.6

    /// How long a "Copied" stays before the button says what it copies again, in seconds (D4).
    /// One length for every copy button, the MCP config's included.
    public static let copiedDwell = 2.0
    /// How long a re-check runs before a row says it is looking, in seconds (D4): a quick answer
    /// never flickers a line in and straight out again.
    public static let quietDelay = 0.3

    /// A Settings floating menu (C2a) opening from its value box: a fade and a short slide this
    /// long, in seconds, on a curve that settles without passing its mark…
    public static let menuOpen = 0.22
    /// …and closing, a little quicker, so a pick is answered at once.
    public static let menuClose = 0.14
    /// How far, in points, the menu slides toward its box as it opens. None under Reduce Motion.
    public static let menuSlide = 6.0
    /// The highlight gliding from row to row under the pointer or the arrow keys, in seconds:
    /// quicker than `select`, because a pointer sweeping a list must not leave it trailing.
    public static let menuGlide = 0.18
    /// How long a picked row shows its check drawing in before the menu closes, in seconds.
    public static let menuPickHold = 0.2

    /// The wash's fade for a pointer arriving (`true`) or leaving (`false`).
    public static func washDuration(entering: Bool) -> Double {
        entering ? washIn : washOut
    }
}

/// One timing curve, described the way SwiftUI's `Animation` is built.
public enum MotionCurve: Equatable, Sendable {
    case easeOut(duration: Double)
    /// SwiftUI's `.spring(response:dampingFraction:)`.
    case spring(response: Double, dampingFraction: Double)

    /// How far past its target the motion travels before it settles, as a fraction of the
    /// distance (0.01 is 1 %). Zero for an ease and for a critically damped spring.
    public var overshoot: Double {
        switch self {
        case .easeOut:
            return 0
        case let .spring(_, zeta):
            guard zeta < 1 else { return 0 }
            return exp(-zeta * .pi / (1 - zeta * zeta).squareRoot())
        }
    }
}
