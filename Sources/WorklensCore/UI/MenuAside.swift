import Foundation

/// The quiet words a Settings floating menu (C2a) shows beside or under a choice.
public enum MenuAside {
    /// `240 an hour` beside `15 seconds`: how many screenshots a capture interval comes to in an
    /// hour, the most it can take (a screenshot that barely changed is skipped). Rounded to a
    /// whole number; nil for an interval of an hour or more, or not a positive one, where "1 an
    /// hour" or less says nothing the interval did not.
    public static func screenshotsAnHour(intervalSeconds: Int, locale: Locale = Format.fixed) -> String? {
        guard intervalSeconds > 0, intervalSeconds < 3600 else { return nil }
        let count = Int((3600 / Double(intervalSeconds)).rounded())
        return L10n.format("%@ an hour", Format.count(count, locale: locale))
    }

    /// One line of a summary written in the language `code` names, shown under the Language menu
    /// for the row the pointer or the keys are on, so the choice is seen rather than read about.
    /// Each line is in its own language whatever the menu's language is. Nil for a language with
    /// no line here (one a layer set by hand).
    public static func languageSample(_ code: String) -> String? {
        samples[code] ?? samples[String(code.prefix { $0 != "-" && $0 != "_" })]
    }

    private static let samples: [String: String] = [
        "en": "You fixed the export bug.",
        "pt-BR": "Você corrigiu o bug da exportação.",
        "pt": "Você corrigiu o bug da exportação.",
        "es": "Corregiste el error de exportación.",
        "fr": "Vous avez corrigé le bug d'export.",
        "de": "Du hast den Export-Fehler behoben.",
        "it": "Hai corretto il bug dell'esportazione.",
    ]
}
