import Foundation

/// A problem as the menu says it: a short fact, and under it in grey what follows from it or
/// what to do (A2, A3).
///
/// Settings and the Activity list have room for a whole sentence; a menu row does not, and the
/// 90-character middle trim that used to make it fit cut sentences in half. So the menu gets its
/// own words. The title stands alone, because on macOS before 14.4 an `NSMenuItem` has no
/// subtitle and the title is all that is drawn. The subtitle ends in `…` only when clicking
/// opens a window, as every other menu item does.
public struct MenuLine: Codable, Sendable, Equatable {
    /// About 40 characters at most: `Couldn't delete the last hour`.
    public let title: String
    /// `The database was busy`, `Open Connections…`, or nil for a title that says it all.
    public let subtitle: String?

    /// The longest a title is meant to be. Written titles are held to it by tests; a title made
    /// from somebody else's sentence is trimmed to `fallbackLimit`.
    public static let titleLimit = 40
    /// The widest a title built from an unwritten sentence gets.
    public static let fallbackLimit = 56
    /// The widest a subtitle gets: room for a day, a clock and a count
    /// (`Summaries return Wednesday 07:00 (138 screenshots waiting)`).
    public static let subtitleLimit = 72

    public init(title: String, subtitle: String? = nil) {
        self.title = MenuRow.trimmed(title, to: MenuLine.fallbackLimit)
        self.subtitle = subtitle.map { MenuRow.trimmed($0, to: MenuLine.subtitleLimit) }
    }

    /// A menu line for a sentence nobody wrote one for: the part before the first colon is the
    /// title and the rest is the subtitle, which is how most of these sentences are shaped
    /// already (`Could not relaunch: …`). A sentence with no colon in a short enough place is
    /// the title alone, trimmed.
    public static func splitting(_ sentence: String) -> MenuLine {
        let flat = sentence.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = flat.range(of: ": ") {
            let head = String(flat[..<colon.lowerBound])
            let tail = String(flat[colon.upperBound...])
            if head.count <= fallbackLimit, !tail.isEmpty {
                return MenuLine(title: head, subtitle: capitalizedFirst(withoutFullStop(tail)))
            }
        }
        return MenuLine(title: withoutFullStop(flat))
    }

    /// A6: the line for a row whose click opens a window. It says so with an ellipsis, as every
    /// other menu item does: the subtitle's own (`Reconnect in Settings…`) when it has one, or
    /// one after the title, which also holds before macOS 14.4 where only the title is drawn.
    public var openingAWindow: MenuLine {
        let ellipsis = "\u{2026}"
        if subtitle?.hasSuffix(ellipsis) == true || title.hasSuffix(ellipsis) { return self }
        return MenuLine(title: title + ellipsis, subtitle: subtitle)
    }

    /// A menu item never ends in a full stop.
    static func withoutFullStop(_ text: String) -> String {
        text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    /// `the database was busy` → `The database was busy`. Leaves `macOS …` alone.
    static func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        if text.hasPrefix("macOS") { return text }
        return first.uppercased() + text.dropFirst()
    }
}
