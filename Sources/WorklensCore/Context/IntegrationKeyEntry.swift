import Foundation

/// A source's key typed straight into its Settings row (B3), the way Gemini's is: one line about
/// what the key looks like while you type, and the reason Connect will not send it.
///
/// Only a source whose whole setup is one key with a known prefix gets the inline field; that is
/// Granola. Calendar's two values and its browser sign-in keep the sheet.
public enum IntegrationKeyEntry {
    /// The one field a source's row can take inline, or nil when it needs the sheet.
    public static func field(for source: ContextSource) -> IntegrationField? {
        let fields = IntegrationSetup.fields(for: source)
        guard fields.count == 1, let field = fields.first, field.expectedPrefix != nil else { return nil }
        return field
    }

    /// What the field says as you type: where to get a key while it is empty or still typing the
    /// prefix, a quiet yes once the prefix is there, and the prefix it expects otherwise.
    public static func liveHint(_ typed: String, for source: ContextSource) -> AccountCaption {
        let value = IntegrationSetup.normalize(typed)
        let brand = name(source)
        guard let prefix = field(for: source)?.expectedPrefix else {
            return AccountCaption(whereToGetOne(source), .muted)
        }
        if value.isEmpty || prefix.hasPrefix(value) {
            return AccountCaption(whereToGetOne(source), .muted)
        }
        if value.hasPrefix(prefix) {
            return AccountCaption(L10n.format("Looks like a %@ key", brand), .ok)
        }
        return AccountCaption(L10n.format("%1$@ keys start with %2$@", brand, prefix), .attention)
    }

    /// Why Connect will not even ask the source, as the sentence that replaces the hint while the
    /// field shakes; nil when the value is worth sending. Empty, a space inside it (a paste that
    /// took more than the key), a known wrong credential, or the wrong prefix.
    public static func refusal(_ typed: String, for source: ContextSource) -> String? {
        let value = IntegrationSetup.normalize(typed)
        guard let field = field(for: source) else { return nil }
        if value.isEmpty {
            return L10n.format("Paste your %@ key first.", name(source))
        }
        if let error = IntegrationSetup.entryError(field, value) { return error }
        if let prefix = field.expectedPrefix, !value.hasPrefix(prefix) {
            return L10n.format("That is not a %1$@ key: they start with %2$@.", name(source), prefix)
        }
        return nil
    }

    /// The source's name in a sentence. Brand names, so not translated.
    public static func name(_ source: ContextSource) -> String {
        switch source {
        case .granola: return "Granola"
        case .calendar: return "Google"
        }
    }

    /// The first thing to do, said under the empty field.
    static func whereToGetOne(_ source: ContextSource) -> String {
        switch source {
        case .granola:
            return L10n.string("In Granola, open Settings → API keys and create a personal key.")
        case .calendar:
            return ""
        }
    }
}
