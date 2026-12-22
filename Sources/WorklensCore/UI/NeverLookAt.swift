import Foundation

/// Privacy's one "Never look at" list (#286): the three blocklists — apps, sites and window
/// titles — as one mixed list with a type chip on each row, and one field that guesses which of
/// the three you are typing. It still writes the three keys it always did; nothing about how an
/// entry matches changes.
public enum NeverLookAt {
    /// An installed app the field can match by name: what Finder calls it, and the identifier the
    /// blocklist stores.
    public struct App: Sendable, Equatable {
        public let name: String
        public let bundleID: String

        public init(name: String, bundleID: String) {
            self.name = name
            self.bundleID = bundleID
        }
    }

    /// What typing `text` would add: the list it goes on and the value written to it.
    public struct Guess: Sendable, Equatable {
        public let list: Blocklist
        public let value: String
        /// The installed app it matched by name, when it did — shown as that name on the row.
        public let appName: String?

        public init(list: Blocklist, value: String, appName: String? = nil) {
            self.list = list
            self.value = value
            self.appName = appName
        }
    }

    /// Apps Daytrace blocks out of the box, by name, for a row whose app is not installed here:
    /// `com.1password.1password` reads "1Password" even on a Mac without it. Keys are lowercased,
    /// since a bundle identifier matches without regard to case.
    static let knownAppNames: [String: String] = [
        "com.1password.1password": "1Password",
        "com.apple.keychainaccess": "Keychain Access",
    ]

    /// The name an app row shows: the installed app's own name without its `.app` (which Finder
    /// shows when every extension is on), else a name Daytrace knows for the identifier, else the
    /// identifier itself.
    public static func appTitle(bundleID: String, installedName: String?) -> String {
        if let installedName {
            var name = installedName.trimmingCharacters(in: .whitespaces)
            if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
            if !name.isEmpty { return name }
        }
        return knownAppNames[bundleID.lowercased()] ?? bundleID
    }

    /// The chip on a row, and on the field while you type.
    public static func chip(_ list: Blocklist) -> String {
        switch list {
        case .apps: return L10n.string("App")
        case .sites: return L10n.string("Site")
        case .titles: return L10n.string("Window title")
        }
    }

    /// Which list `text` belongs on, in this order:
    ///
    /// 1. an installed app's name, matched without regard to case → that app's identifier;
    /// 2. a bundle identifier — reverse DNS whose last part is not a web domain ending, like
    ///    `com.apple.Safari` → the apps list, as typed;
    /// 3. a host, or an address with a scheme or a path — `bank.com`, `https://mail.google.com/x`
    ///    → the sites list, as its host;
    /// 4. anything else — a word, a phrase — → the window titles list, as typed.
    ///
    /// An empty field guesses App, which is what the chip shows before you type.
    public static func guess(_ text: String, apps: [App] = []) -> Guess {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return Guess(list: .apps, value: "") }
        if let app = apps.first(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) {
            return Guess(list: .apps, value: app.bundleID, appName: app.name)
        }
        if let host = host(in: typed) {
            let labels = host.split(separator: ".").map(String.init)
            if !hadWebShape(typed), isBundleIdentifier(labels) {
                return Guess(list: .apps, value: typed)
            }
            return Guess(list: .sites, value: host)
        }
        return Guess(list: .titles, value: typed)
    }

    /// The installed apps the field suggests as you type (F4): up to `limit` whose name contains
    /// `text` without regard to case, those whose name starts with it first, then by name.
    /// Apps whose identifier is in `excluding` (lower-cased) are already on the list and left out.
    public static func suggestions(
        for text: String, in apps: [App], excluding: Set<String> = [], limit: Int = 4
    ) -> [App] {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        var seen: Set<String> = []
        let matches = apps.filter { app in
            app.name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                && !excluding.contains(app.bundleID.lowercased())
                && seen.insert(app.bundleID.lowercased()).inserted
        }
        return matches.sorted { a, b in
            let aStarts = a.name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
            let bStarts = b.name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
            if aStarts != bStarts { return aStarts }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        .prefix(limit)
        .map { $0 }
    }

    /// The host `text` names, when it is shaped like one: dot-separated labels of letters, digits
    /// and hyphens, optionally with a scheme in front and a path, query or port after.
    static func host(in text: String) -> String? {
        guard !text.contains(" ") else { return nil }
        var rest = text
        if let scheme = rest.range(of: "://") { rest = String(rest[scheme.upperBound...]) }
        if let end = rest.firstIndex(where: { "/?#:".contains($0) }) { rest = String(rest[..<end]) }
        let labels = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        for label in labels {
            guard !label.isEmpty, label.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        }
        // `3.5` is a number, not a host.
        guard labels.contains(where: { $0.contains(where: \.isLetter) }) else { return nil }
        return rest
    }

    /// A scheme or a path is only ever typed for a web address.
    static func hadWebShape(_ text: String) -> Bool {
        text.contains("://") || text.contains("/")
    }

    /// `com.apple.Safari`, `org.mozilla.firefox`, `com.1password.1password`: at least three parts,
    /// the first a reverse-DNS root, and the last not a web domain ending. `app.nubank.com.br`
    /// ends in one, so it is a site even though `app` is also a root.
    static func isBundleIdentifier(_ labels: [String]) -> Bool {
        guard labels.count >= 3, let first = labels.first?.lowercased(), let last = labels.last?.lowercased()
        else { return false }
        guard reverseDNSRoots.contains(first) else { return false }
        return !isWebEnding(last)
    }

    static func isWebEnding(_ label: String) -> Bool {
        // Every country code is two letters, and no bundle identifier ends in a two-letter part.
        if label.count == 2, label.allSatisfy(\.isLetter) { return true }
        return webEndings.contains(label)
    }

    static let reverseDNSRoots: Set<String> = [
        "com", "org", "net", "io", "dev", "app", "co", "me", "ai", "us", "de", "uk", "fr", "br",
        "info", "edu", "gov", "tv", "cc", "ch", "nl", "se", "jp", "ru", "cn", "au", "ca",
    ]

    static let webEndings: Set<String> = [
        "com", "org", "net", "io", "dev", "app", "ai", "info", "edu", "gov", "tv", "cc", "co", "me",
        "biz", "xyz", "site", "online", "tech", "cloud", "page", "blog", "shop", "store", "news",
    ]
}

extension NeverLookAt {
    /// The inline confirm on Privacy → Delete → Choose days…:
    /// `Delete 4,312 screenshots from 1–7 Sep?`. The count is the one the eraser will delete —
    /// `DataEraser.count(from:to:)` over the same range — never an estimate.
    public static func deleteQuestion(
        count: Int, from: Date, to: Date, now: Date = Date(), timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let range = Format.dayRange(from: from, to: to, now: now, timeZone: timeZone, locale: locale)
        return count == 1
            ? L10n.format("Delete 1 screenshot from %@?", range)
            : L10n.format("Delete %@ screenshots from %@?", Format.count(count, locale: locale), range)
    }

    /// What the row says when the range holds nothing to delete.
    public static func nothingToDelete(
        from: Date, to: Date, now: Date = Date(), timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        L10n.format(
            "Nothing was captured on %@.",
            Format.dayRange(from: from, to: to, now: now, timeZone: timeZone, locale: locale)
        )
    }
}

// MARK: - One-click delete (F4)

/// Privacy → Delete's chips: the stretches someone deletes most, one click to the count-first
/// confirm. "Choose days…" is the date-range pickers, which keep `deleteQuestion`.
public enum QuickDelete: String, CaseIterable, Sendable {
    case tenMinutes
    case hour
    case today

    /// What the chip says.
    public var title: String {
        switch self {
        case .tenMinutes: return L10n.string("Last 10 minutes")
        case .hour: return L10n.string("Last hour")
        case .today: return L10n.string("Today")
        }
    }

    /// The stretch it deletes, ending now: the same range the menu's "Delete last 10 minutes…"
    /// and "Delete last hour…" use (`DataEraser.recentRange`), and for Today, from local midnight.
    public func range(now: Date = Date(), timeZone: TimeZone = .current) -> (from: Date, to: Date) {
        switch self {
        case .tenMinutes: return (now.addingTimeInterval(-10 * 60), now)
        case .hour: return (now.addingTimeInterval(-60 * 60), now)
        case .today:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            return (calendar.startOfDay(for: now), now)
        }
    }

    /// The inline confirm: `Delete 23 screenshots and their summaries from the last hour?`. The
    /// count is the eraser's own over the same range, never an estimate.
    public func question(count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let n = Format.count(count, locale: locale)
        switch (self, count == 1) {
        case (.tenMinutes, true): return L10n.string("Delete 1 screenshot and its summary from the last 10 minutes?")
        case (.tenMinutes, false): return L10n.format("Delete %@ screenshots and their summaries from the last 10 minutes?", n)
        case (.hour, true): return L10n.string("Delete 1 screenshot and its summary from the last hour?")
        case (.hour, false): return L10n.format("Delete %@ screenshots and their summaries from the last hour?", n)
        case (.today, true): return L10n.string("Delete 1 screenshot and its summary from today?")
        case (.today, false): return L10n.format("Delete %@ screenshots and their summaries from today?", n)
        }
    }

    /// What the row says once the erase has come back: `Deleted 23 screenshots from the last hour.`
    public func done(count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let n = Format.count(count, locale: locale)
        switch (self, count == 1) {
        case (.tenMinutes, true): return L10n.string("Deleted 1 screenshot from the last 10 minutes.")
        case (.tenMinutes, false): return L10n.format("Deleted %@ screenshots from the last 10 minutes.", n)
        case (.hour, true): return L10n.string("Deleted 1 screenshot from the last hour.")
        case (.hour, false): return L10n.format("Deleted %@ screenshots from the last hour.", n)
        case (.today, true): return L10n.string("Deleted 1 screenshot from today.")
        case (.today, false): return L10n.format("Deleted %@ screenshots from today.", n)
        }
    }

    /// The same for Choose days….
    public static func doneDays(count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        count == 1
            ? L10n.string("Deleted 1 screenshot from the days you chose.")
            : L10n.format("Deleted %@ screenshots from the days you chose.", Format.count(count, locale: locale))
    }

    /// What the row says when the stretch holds nothing.
    public var nothingToDelete: String {
        switch self {
        case .tenMinutes: return L10n.string("Nothing was captured in the last 10 minutes.")
        case .hour: return L10n.string("Nothing was captured in the last hour.")
        case .today: return L10n.string("Nothing was captured today.")
        }
    }

    /// The English label the erase's progress row and notice use, like the menu's.
    public var eraseLabel: String {
        switch self {
        case .tenMinutes: return "the last 10 minutes"
        case .hour: return "the last hour"
        case .today: return "today"
        }
    }
}
