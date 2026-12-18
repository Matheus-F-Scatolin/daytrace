import Foundation

/// What a Settings choice shows between the click and the saved value catching up.
///
/// A save writes the file at once, but the value a control is drawn from comes back only after
/// the reload around it has torn the services down and started them again, which is long enough
/// to see: the segmented control's fill sat on the old choice while the saved check had already
/// popped beside it. So the control shows what was picked straight away, holds it until the saved
/// value agrees, and drops it if the save is refused, which puts the saved value back.
public struct PendingChoice<Value: Equatable>: Equatable {
    /// The choice picked and not yet reflected in the saved value.
    public private(set) var pending: Value?
    /// What `pending` was before the latest pick, put back if that pick is refused.
    private var before: Value?

    public init() {}

    /// The choice to draw: the one just picked, or the saved one.
    public func shown(saved: Value) -> Value {
        pending ?? saved
    }

    /// Records a pick. False when it is already the choice shown, so there is nothing to save.
    /// Picking the saved value again while another pick is in flight is still sent on, so the file
    /// ends on what is shown, and held like any other: the earlier pick's reload lands first.
    public mutating func pick(_ value: Value, saved: Value) -> Bool {
        guard value != shown(saved: saved) else { return false }
        before = pending
        pending = value
        return true
    }

    /// The latest pick was refused: show what was shown before it.
    public mutating func refused() {
        pending = before
        before = nil
    }

    /// The saved value changed. Once it is the pick, the pick has landed and is dropped; a value
    /// on its way to it (an earlier pick's reload finishing) leaves the pick in place.
    public mutating func settle(saved: Value) {
        guard pending == saved else { return }
        pending = nil
        before = nil
    }
}
