import Foundation

/// The two motions the menu-bar icon has, as numbers a test can hold (A1, E9).
///
/// An `NSStatusItem` image is a bitmap, not a layer SwiftUI can animate, so each motion is a
/// handful of frames swapped in on a timer: `MenuBarIconMotion` (Worklens) draws them and swaps
/// them, and this file says how many, how far apart and what each one shows.
///
/// - **Cross-fade** (E9): any change of state — paused to capturing, capturing to "!" — blends
///   the old glyph into the new one over 200 ms instead of swapping the bitmap at once.
/// - **Shutter** (A1): Capture now and a delete blink the lens — the dot opens to fill the ring
///   and closes again over 320 ms — then a check sits in the ring for 1.4 s before the icon
///   cross-fades back to its state.
///
/// Under Reduce Motion neither moves: a state change swaps at once, and the shutter is the check
/// alone, appearing and leaving without a blend.
public enum MenuBarMotion {
    /// E9: how long a state change takes to blend, in seconds.
    public static let crossfade: TimeInterval = 0.2
    /// How many frames the blend is cut into, the last of them the new glyph itself.
    public static let crossfadeFrames = 5

    /// A1: the blink, in seconds.
    public static let shutterDuration: TimeInterval = 0.32
    /// How far the dot opens at the height of the blink: 2.5 times its size, which the drawing
    /// clamps to just inside the ring.
    public static let shutterPeak = 2.5
    /// The share of the blink spent opening; the rest closes, a little slower.
    public static let shutterOpening = 0.45
    /// Frames in the blink.
    public static let shutterFrames = 8
    /// How long the check stays after the blink, in seconds.
    public static let checkHold: TimeInterval = 1.4

    /// A9, A10, E9: the HUD that answers something done away from any window — the pause
    /// hotkey, a banner's button, a delete. It springs in from this scale…
    public static let hudEnterScale = 0.92
    /// …holds this long, in seconds…
    public static let hudHold: TimeInterval = 1.1
    /// …or this long when the line is a reason you have to read, not a word you expected…
    public static let hudReadHold: TimeInterval = 1.8
    /// …and fades out over this long. A press while it is up restarts the hold.
    public static let hudFadeOut: TimeInterval = 0.3

    /// The blend fractions of a cross-fade, from the first step after the old glyph to 1 (the new
    /// glyph), or `[1]` under Reduce Motion: the swap with nothing in between.
    public static func crossfadeSteps(reduceMotion: Bool) -> [Double] {
        guard !reduceMotion else { return [1] }
        return (1...crossfadeFrames).map { easeInOut(Double($0) / Double(crossfadeFrames)) }
    }

    /// The seconds between two frames of the cross-fade.
    public static var crossfadeInterval: TimeInterval { crossfade / Double(crossfadeFrames) }

    /// The dot's scale on each frame of the blink, ending back at 1, or empty under Reduce Motion.
    public static func shutterScales(reduceMotion: Bool) -> [Double] {
        guard !reduceMotion else { return [] }
        return (1...shutterFrames).map { frame in
            let t = Double(frame) / Double(shutterFrames)
            let rise: Double
            if t <= shutterOpening {
                rise = easeInOut(t / shutterOpening)
            } else {
                rise = 1 - easeInOut((t - shutterOpening) / (1 - shutterOpening))
            }
            return 1 + (shutterPeak - 1) * rise
        }
    }

    /// The seconds between two frames of the blink.
    public static var shutterInterval: TimeInterval { shutterDuration / Double(shutterFrames) }

    /// A symmetric ease, so a blend starts and lands gently.
    static func easeInOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }
}
