import Foundation
import Testing

@testable import WorklensCore

/// Privacy's mixed "Never look at" list (#286): which of the three blocklists a typed entry goes
/// on, and the delete confirm's sentence.
@Suite("Never look at")
struct NeverLookAtTests {
    private let apps = [
        NeverLookAt.App(name: "1Password", bundleID: "com.1password.1password"),
        NeverLookAt.App(name: "Messages", bundleID: "com.apple.MobileSMS"),
    ]

    @Test("an installed app's name becomes its bundle identifier, in any case")
    func appByName() {
        #expect(NeverLookAt.guess("1password", apps: apps)
            == NeverLookAt.Guess(list: .apps, value: "com.1password.1password", appName: "1Password"))
        #expect(NeverLookAt.guess("  Messages ", apps: apps).value == "com.apple.MobileSMS")
    }

    @Test("an app row shows the app's name, a known name when it is not installed, else the identifier")
    func appTitles() {
        #expect(NeverLookAt.appTitle(bundleID: "com.apple.keychainaccess", installedName: "Keychain Access.app")
            == "Keychain Access")
        #expect(NeverLookAt.appTitle(bundleID: "com.apple.Safari", installedName: "Safari") == "Safari")
        #expect(NeverLookAt.appTitle(bundleID: "com.1password.1password", installedName: nil) == "1Password")
        #expect(NeverLookAt.appTitle(bundleID: "COM.1Password.1Password", installedName: nil) == "1Password")
        #expect(NeverLookAt.appTitle(bundleID: "com.example.Gone", installedName: nil) == "com.example.Gone")
        #expect(NeverLookAt.appTitle(bundleID: "com.example.Odd", installedName: ".app") == "com.example.Odd")
    }

    @Test("a bundle identifier goes on the apps list as typed")
    func bundleIdentifiers() {
        for id in ["com.apple.Safari", "org.mozilla.firefox", "com.tinyspeck.slackmacgap", "com.1password.1password"] {
            #expect(NeverLookAt.guess(id) == NeverLookAt.Guess(list: .apps, value: id), "\(id)")
        }
    }

    @Test("a host or an address goes on the sites list, as its host")
    func sites() {
        #expect(NeverLookAt.guess("bank.com") == NeverLookAt.Guess(list: .sites, value: "bank.com"))
        #expect(NeverLookAt.guess("mail.google.com").list == .sites)
        #expect(NeverLookAt.guess("app.nubank.com.br") == NeverLookAt.Guess(list: .sites, value: "app.nubank.com.br"))
        #expect(NeverLookAt.guess("https://mail.google.com/mail/u/0") == NeverLookAt.Guess(list: .sites, value: "mail.google.com"))
        #expect(NeverLookAt.guess("nubank.com.br:443").value == "nubank.com.br")
        // A path makes even a reverse-DNS shape an address.
        #expect(NeverLookAt.guess("com.example.www/login").list == .sites)
    }

    @Test("a word or a phrase is a window title")
    func titles() {
        #expect(NeverLookAt.guess("Private") == NeverLookAt.Guess(list: .titles, value: "Private"))
        #expect(NeverLookAt.guess("Private Browsing").list == .titles)
        #expect(NeverLookAt.guess("Signal", apps: apps).list == .titles)
        #expect(NeverLookAt.guess("3.5").list == .titles)
        #expect(NeverLookAt.guess("v1.2 notes").list == .titles)
    }

    @Test("an empty field shows App, and every list has a chip")
    func emptyAndChips() {
        #expect(NeverLookAt.guess("   ").list == .apps)
        #expect(NeverLookAt.chip(.apps) == "App")
        #expect(NeverLookAt.chip(.sites) == "Site")
        #expect(NeverLookAt.chip(.titles) == "Window title")
    }

    /// The span is the locale's own (`DateIntervalFormatter`) with its dash made a hyphen, spaced
    /// where Foundation spaced it.
    @Test("the delete confirm names the number and the days")
    func deleteQuestion() {
        let utc = TimeZone(identifier: "UTC")!
        let gb = Locale(identifier: "en_GB")
        let now = Date(timeIntervalSince1970: 1_790_157_600)  // 2026-09-23
        let first = Date(timeIntervalSince1970: 1_788_264_000)  // 2026-09-01 12:00
        let seventh = first.addingTimeInterval(6 * 86_400)
        #expect(NeverLookAt.deleteQuestion(count: 4_312, from: first, to: seventh, now: now, timeZone: utc, locale: gb)
            == "Delete 4,312 screenshots from 1 - 7 Sep?")
        #expect(NeverLookAt.deleteQuestion(count: 1, from: seventh, to: seventh, now: now, timeZone: utc, locale: gb)
            == "Delete 1 screenshot from 7 Sep?")
        let august = first.addingTimeInterval(-2 * 86_400)
        #expect(NeverLookAt.deleteQuestion(count: 12, from: august, to: seventh, now: now, timeZone: utc, locale: gb)
            == "Delete 12 screenshots from 30 Aug - 7 Sep?")
        // The user's grouping, not a hand-written comma.
        let de = Locale(identifier: "de_DE")
        #expect(NeverLookAt.deleteQuestion(count: 4_312, from: first, to: seventh, now: now, timeZone: utc, locale: de)
            .contains("4.312"))
    }
}

/// Privacy → Never look at's suggestions as you type (F4).
@Suite("Never look at suggestions")
struct NeverLookAtSuggestionTests {
    private let apps = [
        NeverLookAt.App(name: "Slack", bundleID: "com.tinyspeck.slackmacgap"),
        NeverLookAt.App(name: "Signal", bundleID: "org.whispersystems.signal-desktop"),
        NeverLookAt.App(name: "Microsoft Teams", bundleID: "com.microsoft.teams2"),
        NeverLookAt.App(name: "Messages", bundleID: "com.apple.MobileSMS"),
        NeverLookAt.App(name: "Notes", bundleID: "com.apple.Notes"),
        NeverLookAt.App(name: "Safari", bundleID: "com.apple.Safari"),
        NeverLookAt.App(name: "Slack", bundleID: "com.tinyspeck.slackmacgap"),
    ]

    @Test("names containing the text, those starting with it first, each app once")
    func matching() {
        #expect(NeverLookAt.suggestions(for: "sla", in: apps).map(\.name) == ["Slack"])
        #expect(NeverLookAt.suggestions(for: "s", in: apps).map(\.name) == ["Safari", "Signal", "Slack", "Messages"])
        #expect(NeverLookAt.suggestions(for: "  TEAMS ", in: apps).map(\.name) == ["Microsoft Teams"])
        #expect(NeverLookAt.suggestions(for: "", in: apps).isEmpty)
    }

    @Test("an app already on the list is not suggested again")
    func excluding() {
        #expect(NeverLookAt.suggestions(for: "sla", in: apps, excluding: ["com.tinyspeck.slackmacgap"]).isEmpty)
        #expect(NeverLookAt.suggestions(for: "es", in: apps, limit: 1).count == 1)
    }
}

/// Privacy → Delete's one-click chips (F4).
@Suite("Quick delete")
struct QuickDeleteTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let gb = Locale(identifier: "en_GB")
    private let now = Date(timeIntervalSince1970: 1_790_121_600 + 14 * 3600 + 5 * 60)  // 2026-09-23 14:05 UTC

    @Test("each chip covers the stretch it names, ending now")
    func ranges() {
        #expect(QuickDelete.tenMinutes.range(now: now, timeZone: utc) == (now.addingTimeInterval(-600), now))
        #expect(QuickDelete.hour.range(now: now, timeZone: utc) == (now.addingTimeInterval(-3600), now))
        let today = QuickDelete.today.range(now: now, timeZone: utc)
        #expect(today.from == Date(timeIntervalSince1970: 1_790_121_600))
        #expect(today.to == now)
        // Today starts at the local midnight, not UTC's.
        let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!
        #expect(QuickDelete.today.range(now: now, timeZone: saoPaulo).from == Date(timeIntervalSince1970: 1_790_121_600 + 3 * 3600))
    }

    @Test("the confirm names the count, in the user's grouping, and the stretch")
    func questions() {
        #expect(QuickDelete.hour.question(count: 23, locale: gb) == "Delete 23 screenshots and their summaries from the last hour?")
        #expect(QuickDelete.today.question(count: 1_204, locale: gb) == "Delete 1,204 screenshots and their summaries from today?")
        #expect(QuickDelete.tenMinutes.question(count: 1, locale: gb) == "Delete 1 screenshot and its summary from the last 10 minutes?")
        #expect(QuickDelete.today.question(count: 4_312, locale: Locale(identifier: "de_DE")).contains("4.312"))
        #expect(QuickDelete.hour.nothingToDelete == "Nothing was captured in the last hour.")
    }

    @Test("the row then says how many went, and from when")
    func done() {
        #expect(QuickDelete.hour.done(count: 23, locale: gb) == "Deleted 23 screenshots from the last hour.")
        #expect(QuickDelete.today.done(count: 1_204, locale: gb) == "Deleted 1,204 screenshots from today.")
        #expect(QuickDelete.tenMinutes.done(count: 1, locale: gb) == "Deleted 1 screenshot from the last 10 minutes.")
        #expect(QuickDelete.doneDays(count: 412, locale: gb) == "Deleted 412 screenshots from the days you chose.")
        #expect(QuickDelete.doneDays(count: 1, locale: gb) == "Deleted 1 screenshot from the days you chose.")
    }
}
