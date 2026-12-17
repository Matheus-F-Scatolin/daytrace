import Foundation

/// Settings → Projects (F3): what a refused edit says on the row that was refused, in a sentence a
/// person reads, and which fix the row offers right under it.
///
/// `ProjectCatalogError.description` stays as it is: it is the CLI's wording, with keys and the
/// `worklens projects …` command that undoes the obstacle. Settings never shows a key or a shell
/// command, so it names projects by their names and offers the fix as a button.
public enum ProjectsCopy {
    /// The button a refused edit offers beside its sentence.
    public enum Fix: Equatable, Sendable {
        /// Delete was refused because stretches are filed under the project by hand: merging it
        /// into another keeps them, and the project goes with the merge.
        case mergeInto
        /// The name is already another project's: scroll to that project's row.
        case show(projectKey: String)
    }

    /// The sentence under the refused row. `names` maps a project key to the name it shows; a
    /// key with no name (one the catalog no longer has) reads as the key itself.
    public static func sentence(
        for error: Error, names: [String: String], locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard let error = error as? ProjectCatalogError else {
            return L10n.string("Daytrace could not save that change. Try again, or reload Settings.")
        }
        func name(_ key: String) -> String { names[key] ?? key }
        switch error {
        case .unknownProject:
            return L10n.string("That project is gone. The list now shows what is left.")
        case let .unknownAlias(alias, key):
            return L10n.format("%@ no longer goes by “%@”.", name(key), alias)
        case let .spellingTaken(spelling, owner):
            return L10n.format("“%@” already names %@. Remove it there first, or pick another name.", spelling, name(owner))
        case .cannotMergeIntoItself:
            return L10n.string("A project cannot be merged into itself.")
        case .emptyName:
            return L10n.string("A project needs a name.")
        case let .houseTaken(owner):
            return L10n.format("%@ is already marked as the firm you work at.", name(owner))
        case let .mergeWouldDropHouse(house, target):
            return L10n.format(
                "%@ is marked as the firm you work at, and %@ as another kind, so this merge would lose that mark. Merge %@ into %@ instead.",
                name(house), name(target), name(target), name(house))
        case let .invalidRule(_, value):
            return L10n.format("“%@” is not something Daytrace can match on.", value)
        case let .ruleTaken(value, owner):
            return L10n.format("“%@” already files time under %@. Remove it there first.", value, name(owner))
        case let .unknownRule(_, value):
            return L10n.format("No project files time by “%@” any more.", value)
        case let .assignmentsPointAt(key, count):
            return count == 1
                ? L10n.format(
                    "You filed 1 stretch of your timeline under %@ by hand. Merge %@ into another project to keep it; it goes away with the merge.",
                    name(key), name(key))
                : L10n.format(
                    "You filed %@ stretches of your timeline under %@ by hand. Merge %@ into another project to keep them; it goes away with the merge.",
                    Format.count(count, locale: locale), name(key), name(key))
        }
    }

    /// The question the inline confirm asks before a merge (D7), which cannot be undone: what
    /// moves from `source` to `target`. "Merge Acme Web into Acme? Its 14 stretches and 2 aliases
    /// move to Acme." With nothing filed by hand and no aliases, the name alone moves.
    public static func mergeQuestion(
        source: String, target: String, stretches: Int, aliases: Int, locale: Locale = .autoupdatingCurrent
    ) -> String {
        let stretchPart: String? = switch stretches {
        case ...0: nil
        case 1: L10n.string("1 stretch")
        default: L10n.format("%@ stretches", Format.count(stretches, locale: locale))
        }
        let aliasPart: String? = switch aliases {
        case ...0: nil
        case 1: L10n.string("1 alias")
        default: L10n.format("%@ aliases", Format.count(aliases, locale: locale))
        }
        switch (stretchPart, aliasPart) {
        case let (stretch?, alias?):
            return L10n.format("Merge %@ into %@? Its %@ and %@ move to %@.", source, target, stretch, alias, target)
        case let (part?, nil), let (nil, part?):
            return (stretches + aliases) == 1
                ? L10n.format("Merge %@ into %@? Its %@ moves to %@.", source, target, part, target)
                : L10n.format("Merge %@ into %@? Its %@ move to %@.", source, target, part, target)
        case (nil, nil):
            return L10n.format("Merge %@ into %@? %@ becomes another name for %@.", source, target, source, target)
        }
    }

    /// The fix the refused row offers, or nil when the sentence is the whole answer.
    public static func fix(for error: Error) -> Fix? {
        switch error as? ProjectCatalogError {
        case .assignmentsPointAt: return .mergeInto
        case let .spellingTaken(_, owner): return .show(projectKey: owner)
        case let .ruleTaken(_, owner): return .show(projectKey: owner)
        default: return nil
        }
    }
}
