import Foundation

/// The words around the sample week (#349, #350). Second person, no dashes (`docs/copy.md`).
public enum SampleWeekCopy {
    /// The ribbon on the Today and Weeks pages while the sample is shown (I7): what you are
    /// looking at, and under it that none of it is yours.
    public static var ribbon: String { L10n.string("You are looking at a sample week.") }
    public static var ribbonDetail: String {
        L10n.string("Every day in it is invented, so nothing here is yours.")
    }

    /// The ribbon's button, and the VoiceOver name it is read by.
    public static var leave: String { L10n.string("Leave sample week") }

    /// The ribbon's status line once the welcome is finished and nothing is in the way, beside
    /// a breathing dot (I1). No number: the first summary depends on the capture interval and the
    /// provider, so the wait is said, never counted.
    public static var waiting: String {
        L10n.string("Waiting for your first summary. It shows up in about a minute.")
    }

    /// The ribbon while the sample is still being built, beside a spinner (I7).
    public static var opening: String { L10n.string("Opening the sample week\u{2026}") }
    public static var openingDetail: String { L10n.string("It is rebuilt for today, on this Mac.") }

    /// The pill beside the page's date heading while the sample is shown (I7).
    public static var pill: String { L10n.string("Sample") }

    /// The ribbon's way back to the welcome window while a step of it is still off (I1).
    public static var continueSetup: String { L10n.string("Continue setting up") }

    /// The ribbon once your first summary has landed while you were reading the sample (I1): it
    /// offers your day rather than swapping the page under your pointer.
    public static var arrivedTitle: String { L10n.string("Your first summary is in.") }
    public static var arrivedPlain: String { L10n.string("Your own day is on the Today page.") }
    public static var showMyDay: String { L10n.string("Show my day") }
    public static var stayHere: String { L10n.string("Stay here") }

    /// The offer's second line: your first summary in quotes, as the banner would quote it, or
    /// the plain line when there is nothing quotable.
    public static func arrivedLine(quoting summary: String?) -> String {
        quotable(summary).map { "\u{201C}\($0)\u{201D}" } ?? arrivedPlain
    }

    /// Your own Today before anything was ever summarized (G4, I7): what is happening, and the
    /// way back to the sample.
    public static var waitingTitle: String { L10n.string("Waiting for your first summary") }
    public static var waitingDetail: String {
        L10n.string("Daytrace records on its own from now on. Your first summary shows up here in about a minute.")
    }
    public static var lookAgain: String { L10n.string("Look at the sample week again") }

    /// Settings → General's Getting started card (F2; it lived on Advanced before).
    public static var settingTitle: String { L10n.string("Sample week") }
    public static var settingDetail: String {
        L10n.string("An invented week to look around in. It never leaves this Mac.")
    }
    public static var show: String { L10n.string("Show sample week") }

    /// The one notification, on your first real summary.
    public static var startedTitle: String { L10n.string("Your day has started.") }
    public static var startedBody: String {
        L10n.string("The sample week is gone. Click to open your Today page.")
    }

    /// The same notification's body when there is a summary to quote: the proof that capture,
    /// Screen Recording and the way you summarize all work, in the words the timeline will use. A click
    /// opens the Today page. Without a quotable summary (none, or marked sensitive), the plain
    /// body above.
    public static func startedBody(quoting summary: String?) -> String {
        guard let quote = quotable(summary) else { return startedBody }
        return L10n.format("Daytrace summarized your first screenshot: “%@” Click to open the Today page.", quote)
    }

    /// The longest summary a banner quotes. macOS cuts a banner at a few lines anyway; this keeps
    /// the click hint from being the part that is cut.
    static let quoteLimit = 160

    /// A stored summary as a banner can show it: one line, no Markdown marks, no dashes, and at
    /// most `quoteLimit` characters, cut at a word. Nil when nothing is left, and nil when the
    /// model quoted a web address: a banner sits on screen and in Notification Center for anyone
    /// to read, so a summary that names one is not quoted at all.
    static func quotable(_ summary: String?) -> String? {
        guard let summary else { return nil }
        let lowered = summary.lowercased()
        guard !lowered.contains("://"), !lowered.contains("www.") else { return nil }
        let plain = NoEmDash.replaced(summary)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !plain.isEmpty else { return nil }
        guard plain.count > quoteLimit else { return plain }
        let head = plain.prefix(quoteLimit)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}
