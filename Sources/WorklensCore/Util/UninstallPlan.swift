import Foundation
import GRDB

/// What leaving Daytrace removes, read from `scripts/uninstall.sh --list` (H9).
///
/// The script is the one source of truth for what an install left behind; it looks, and this
/// turns its tab-separated lines into the rows Settings → Advanced → **Uninstall Daytrace…**
/// shows. One row per kind of thing, in the order a person thinks of them: the app first, the
/// source last. The data is never a row: it is the separate, unticked "Also delete your data".
public struct UninstallPlan: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case app, cert, mcp, permissions, google, prefs, command, source
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let kind: Kind
        public let title: String
        public let detail: String
        public var id: String { kind.rawValue }
    }

    public var items: [Item]
    /// The data folder and its size in kilobytes, when there is data.
    public var data: (path: String, kilobytes: Int)?
    /// Claude Desktop is open, so its entry stays until it is quit and this runs again.
    public var claudeDesktopOpen: Bool

    public static func == (lhs: UninstallPlan, rhs: UninstallPlan) -> Bool {
        lhs.items == rhs.items && lhs.data?.path == rhs.data?.path
            && lhs.data?.kilobytes == rhs.data?.kilobytes && lhs.claudeDesktopOpen == rhs.claudeDesktopOpen
    }

    /// Nothing of Daytrace is left on this Mac but, at most, the data.
    public var isEmpty: Bool { items.isEmpty }

    public static func parse(_ output: String, home: String = NSHomeDirectory()) -> UninstallPlan {
        var apps: [String] = []
        var certs: [String] = []
        var mcp: [String] = []
        var commands: [String] = []
        var kinds = Set<Kind>()
        var data: (String, Int)?
        var desktopOpen = false
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let head = fields.first else { continue }
            let value = fields.count > 1 ? fields[1] : ""
            switch head {
            case "app": apps.append(tilde(value, home: home)); kinds.insert(.app)
            case "cert": certs.append(value); kinds.insert(.cert)
            case "mcp":
                mcp.append(value); kinds.insert(.mcp)
                if value == "Claude Desktop", fields.count > 3, fields[3] == "open" { desktopOpen = true }
            case "permissions": kinds.insert(.permissions)
            case "google": kinds.insert(.google)
            case "prefs": kinds.insert(.prefs)
            case "command": commands.append(tilde(value, home: home)); kinds.insert(.command)
            case "source": kinds.insert(.source)
            case "data": data = (value, fields.count > 2 ? Int(fields[2]) ?? 0 : 0)
            default: continue // `running`, `keep-source` and kinds a newer script may add
            }
        }

        var items: [Item] = []
        for kind in Kind.allCases where kinds.contains(kind) {
            items.append(item(kind, apps: apps, certs: certs, mcp: mcp, commands: commands))
        }
        return UninstallPlan(items: items, data: data, claudeDesktopOpen: desktopOpen)
    }

    private static func item(
        _ kind: Kind, apps: [String], certs: [String], mcp: [String], commands: [String]
    ) -> Item {
        switch kind {
        case .app:
            return Item(kind: kind, title: L10n.string("Daytrace"), detail: list(apps))
        case .cert:
            return Item(
                kind: kind, title: L10n.string("Its signing certificate"),
                detail: L10n.format("“%@”, its key and its trust setting", certs.first ?? "Daytrace Dev")
            )
        case .mcp:
            return Item(
                kind: kind,
                title: mcp.count == 1
                    ? L10n.format("The entry in %@", mcp[0])
                    : L10n.format("The entries in %@", list(mcp)),
                detail: L10n.string("Your other servers stay.")
            )
        case .permissions:
            return Item(
                kind: kind, title: L10n.string("Its macOS permissions"),
                detail: L10n.string("Screen Recording, Accessibility and Automation")
            )
        case .google:
            return Item(
                kind: kind, title: L10n.string("The Google Calendar sign-in"),
                detail: L10n.string("The token in your keychain")
            )
        case .prefs:
            return Item(
                kind: kind, title: L10n.string("Its preferences and caches"), detail: L10n.string("In your Library folder")
            )
        case .command:
            return Item(kind: kind, title: L10n.string("The daytrace command"), detail: list(commands))
        case .source:
            return Item(
                kind: kind, title: L10n.string("The source it updates from"), detail: L10n.string("In Application Support")
            )
        }
    }

    private static func list(_ values: [String]) -> String {
        // "%@ and %@", the catalog's own words, rather than ListFormatter, whose language is the
        // Mac's and not necessarily the app's.
        guard values.count > 1, let last = values.last else { return values.first ?? "" }
        return L10n.format("%@ and %@", values.dropLast().joined(separator: ", "), last)
    }

    /// `/Users/you/.local/bin/worklens` reads as `~/.local/bin/worklens`.
    static func tilde(_ path: String, home: String) -> String {
        guard !home.isEmpty, home != "/", path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// "3.2 GB · 41 days of screenshots and summaries", for the data checkbox.
    public static func dataLine(kilobytes: Int, days: Int?, locale: Locale = .autoupdatingCurrent) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let size = formatter.string(fromByteCount: Int64(kilobytes) * 1024)
        guard let days, days > 0 else { return size }
        return L10n.format(
            "%@ · %@", size, L10n.plural(
                count: days, one: "%lld day of screenshots and summaries",
                other: "%lld days of screenshots and summaries"
            )
        )
    }

    /// The line that unfolds under the ticked data checkbox: "41 days of screenshots, summaries
    /// and settings go too. This cannot be undone.", or, when no day can be counted (no captures
    /// yet, only settings), the same without a number rather than "0 days".
    public static func deleteDataWarning(days: Int?) -> String {
        guard let days, days > 0 else {
            return L10n.string("Your screenshots, summaries and settings go too. This cannot be undone.")
        }
        return L10n.plural(
            count: days,
            one: "%lld day of screenshots, summaries and settings go too. This cannot be undone.",
            other: "%lld days of screenshots, summaries and settings go too. This cannot be undone.")
    }

    /// How many local days have a capture: the "41 days" the data checkbox and its warning
    /// name.
    public static func capturedDays(_ db: Database) -> Int? {
        try? db.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(DISTINCT date(captured_at, 'localtime')) FROM captures")
        }
    }
}
