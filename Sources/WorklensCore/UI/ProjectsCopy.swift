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
        func name(_ key: String) -> String { names[key] ?? key }
        if let error = error as? CatalogEditorError { return editorSentence(error, names: names, locale: locale) }
        if let error = error as? TaxonomyError {
            switch error {
            case .invalidFile:
                return L10n.string("Daytrace could not read your project list, so nothing was changed.")
            case .invalidTaxonomy:
                return L10n.string("Daytrace did not save that change: your project list would not have been valid.")
            }
        }
        guard let error = error as? ProjectCatalogError else {
            return L10n.string("Daytrace could not save that change. Try again, or reload Settings.")
        }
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
            return stretchesFiled(name(key), count: count, locale: locale)
        }
    }

    /// Delete refused while stretches are filed under the project by hand.
    private static func stretchesFiled(_ name: String, count: Int, locale: Locale) -> String {
        count == 1
            ? L10n.format(
                "You filed 1 stretch of your timeline under %@ by hand. Merge %@ into another project to keep it; it goes away with the merge.",
                name, name)
            : L10n.format(
                "You filed %@ stretches of your timeline under %@ by hand. Merge %@ into another project to keep them; it goes away with the merge.",
                Format.count(count, locale: locale), name, name)
    }

    /// An alias the project already goes by, or its own name: the editor would change nothing, so
    /// Settings says so on the row instead of closing the field without a word.
    public static func alreadyGoesBy(project: String, alias: String) -> String {
        L10n.format("%@ already goes by “%@”.", project, alias)
    }

    /// An edit that went through but changed nothing, because the catalog was already that way.
    public static var nothingChanged: String {
        L10n.string("Nothing changed: it was already that way.")
    }

    /// #52: a refusal from `CatalogEditor`, the one writer every Settings edit and Undo goes
    /// through. `description` stays the CLI's and the agents' wording; this one names projects by
    /// their names and never shows a key, a rule id or a change number.
    private static func editorSentence(_ error: CatalogEditorError, names: [String: String], locale: Locale) -> String {
        func name(_ key: String) -> String { names[key] ?? key }
        switch error {
        case .unknownProject:
            return L10n.string("That project is gone. The list now shows what is left.")
        case .unknownGroup:
            return L10n.string("That group is gone. Pick another one.")
        case .unknownEntity:
            return L10n.string("That organisation or person is gone.")
        case .unknownRule:
            return L10n.string("That rule is gone already.")
        case .unknownChange:
            return L10n.string("That change is no longer in the list.")
        case let .keyTaken(key):
            return L10n.format("%@ is already in your list. Pick another name.", name(key))
        case let .spellingTaken(spelling, owner):
            return L10n.format("“%@” already names %@. Remove it there first, or pick another name.", spelling, name(owner))
        case .emptyName:
            return L10n.string("A project needs a name.")
        case .cannotMergeIntoItself:
            return L10n.string("A project cannot be merged into itself.")
        case let .mergeWouldDropHouse(key):
            return L10n.format("%@ is the firm you work at, so it stays. Merge the other project into %@ instead.", name(key), name(key))
        case let .neverMerge(a, b):
            return L10n.format("%@ and %@ were kept apart before, so Daytrace does not merge them.", name(a), name(b))
        case let .negativeRuleBlocks(key):
            // The project is gone, so `names` rarely has it; never show its key instead.
            guard let known = names[key] else {
                return L10n.string("That project was taken back before, so Daytrace does not bring it back under that name.")
            }
            return L10n.format("%@ was taken back before, so Daytrace does not bring it back under that name.", known)
        case let .forgottenEntity(spelling):
            return L10n.format("“%@” was forgotten, so Daytrace does not learn it again.", spelling)
        case .invalidRule:
            return L10n.string("Daytrace cannot match on that.")
        case .ruleTaken:
            return L10n.string("That rule is already there.")
        case .emptyRange:
            return L10n.string("That stretch is empty. Its start has to come before its end.")
        case .alreadyUndone:
            return L10n.string("That change was already undone.")
        case .cannotUndoUndo:
            return L10n.string("That line is itself an undo. Make the change again instead.")
        case .changedSince:
            return L10n.string("Something this change touched has changed since. Undo the later change first, so it is not lost.")
        case .invalidTaxonomy:
            return L10n.string("Daytrace did not save that change: your project list would not have been valid.")
        case let .stretchesFiled(key, count):
            return stretchesFiled(name(key), count: count, locale: locale)
        case let .projectHasTime(key):
            return L10n.format("Time is filed under %@. Merge it into another project instead.", name(key))
        case .batchMovesTime:
            return L10n.string("Several changes as one line cannot file or move time.")
        case .invalidKey:
            return L10n.string("A project's key is lowercase words, with no colon or slash. Pick another key.")
        }
    }

    /// The question the inline confirm asks before a merge (D7): what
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
        if let error = error as? CatalogEditorError {
            switch error {
            case let .spellingTaken(_, owner): return .show(projectKey: owner)
            case let .keyTaken(key): return .show(projectKey: key)
            case .stretchesFiled: return .mergeInto
            default: return nil
            }
        }
        switch error as? ProjectCatalogError {
        case .assignmentsPointAt: return .mergeInto
        case let .spellingTaken(_, owner): return .show(projectKey: owner)
        case let .ruleTaken(_, owner): return .show(projectKey: owner)
        default: return nil
        }
    }
}
