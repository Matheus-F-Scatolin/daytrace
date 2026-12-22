import Foundation

/// What is open on a Settings page, in the order it opened: an inline question, the date pickers,
/// a half-typed new project. Esc closes the newest one, and leaves the page only when none is left.
public struct EscapeLayers: Sendable, Equatable {
    private var open: [UUID] = []

    public init() {}

    /// The one Esc closes.
    public var top: UUID? { open.last }

    /// Opening one again moves it to the front.
    public mutating func opened(_ id: UUID) {
        open.removeAll { $0 == id }
        open.append(id)
    }

    public mutating func closed(_ id: UUID) {
        open.removeAll { $0 == id }
    }
}
