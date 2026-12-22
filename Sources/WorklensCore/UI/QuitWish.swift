import Foundation

/// Connect or Disconnect pressed while Claude Desktop is open (UX 41). That app keeps its settings
/// in memory and writes the file back out while it runs, so the press is kept and carried out
/// once it has quit. Daytrace never quits it.
public enum QuitWish: Sendable, Equatable {
    case connect
    case disconnect

    /// The row's line while it waits.
    public func line(_ client: String) -> String {
        switch self {
        case .connect: L10n.format("Connects as soon as you quit %@", client)
        case .disconnect: L10n.format("Disconnects as soon as you quit %@", client)
        }
    }

    /// How long after the quit is announced before the file is written, and how often it looks
    /// again while the process is still going away.
    public static let settle = 0.45

    /// Nothing is written until the process has really ended.
    public static func mayWrite(clientRunning: Bool) -> Bool { !clientRunning }
}
