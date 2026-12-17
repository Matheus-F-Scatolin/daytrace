import Foundation
import Testing

@testable import WorklensCore

/// Settings → Projects (F3): a refused edit reads as a sentence with names, never a key or a
/// `worklens` command, and offers the fix that clears it.
@Suite("Projects copy")
struct ProjectsCopyTests {
    private let names = ["acme": "Acme", "daytrace": "Daytrace", "reading": "Reading"]
    private let gb = Locale(identifier: "en_GB")

    @Test("a delete refused by hand-filed stretches names the project and the count, and offers a merge")
    func assignments() {
        let many = ProjectCatalogError.assignmentsPointAt("acme", 1_200)
        #expect(ProjectsCopy.sentence(for: many, names: names, locale: gb)
            == "You filed 1,200 stretches of your timeline under Acme by hand. Merge Acme into another project to keep them; it goes away with the merge.")
        let one = ProjectCatalogError.assignmentsPointAt("acme", 1)
        #expect(ProjectsCopy.sentence(for: one, names: names, locale: gb)
            == "You filed 1 stretch of your timeline under Acme by hand. Merge Acme into another project to keep it; it goes away with the merge.")
        #expect(ProjectsCopy.fix(for: many) == .mergeInto)
    }

    @Test("a name another project has points at that project")
    func spellingTaken() {
        let error = ProjectCatalogError.spellingTaken("dt", "daytrace")
        #expect(ProjectsCopy.sentence(for: error, names: names)
            == "“dt” already names Daytrace. Remove it there first, or pick another name.")
        #expect(ProjectsCopy.fix(for: error) == .show(projectKey: "daytrace"))
    }

    @Test("no sentence carries a backtick, a worklens command or a bare key it has a name for")
    func noCLIWording() {
        let errors: [ProjectCatalogError] = [
            .unknownProject("acme"), .unknownAlias("dt", "daytrace"), .spellingTaken("dt", "daytrace"),
            .cannotMergeIntoItself("acme"), .emptyName, .houseTaken("daytrace"),
            .mergeWouldDropHouse("daytrace", "acme"), .invalidRule(.repo, "x"),
            .ruleTaken("x", "acme"), .unknownRule(.urlPrefix, "x"), .assignmentsPointAt("reading", 3),
        ]
        for error in errors {
            let sentence = ProjectsCopy.sentence(for: error, names: names)
            #expect(!sentence.contains("`"), "\(error)")
            #expect(!sentence.contains("worklens"), "\(error)")
            #expect(!sentence.contains("\"acme\"") && !sentence.contains("\"daytrace\""), "\(error)")
            #expect(sentence.first?.isUppercase == true || sentence.first == "“", "\(error)")
            #expect(sentence.hasSuffix("."), "\(error)")
        }
        #expect(ProjectsCopy.fix(for: ProjectCatalogError.emptyName) == nil)
    }

    @Test("the house merge names both projects and the way round that works")
    func house() {
        #expect(ProjectsCopy.sentence(for: ProjectCatalogError.mergeWouldDropHouse("daytrace", "acme"), names: names)
            == "Daytrace is marked as the firm you work at, and Acme as another kind, so this merge would lose that mark. Merge Acme into Daytrace instead.")
    }

    @Test("an error that is not the catalog's still reads as a sentence")
    func other() {
        struct Boom: Error {}
        #expect(ProjectsCopy.sentence(for: Boom(), names: names)
            == "Daytrace could not save that change. Try again, or reload Settings.")
        #expect(ProjectsCopy.fix(for: Boom()) == nil)
        // A key the list no longer has reads as itself rather than vanishing.
        #expect(ProjectsCopy.sentence(for: ProjectCatalogError.spellingTaken("x", "gone"), names: names).contains("gone"))
    }

    @Test("D7: the merge question says what moves, with the counts, and the name alone when nothing else does")
    func mergeQuestion() {
        #expect(ProjectsCopy.mergeQuestion(source: "Acme Web", target: "Acme", stretches: 14, aliases: 2, locale: gb)
            == "Merge Acme Web into Acme? Its 14 stretches and 2 aliases move to Acme.")
        #expect(ProjectsCopy.mergeQuestion(source: "Acme Web", target: "Acme", stretches: 1, aliases: 1, locale: gb)
            == "Merge Acme Web into Acme? Its 1 stretch and 1 alias move to Acme.")
        #expect(ProjectsCopy.mergeQuestion(source: "Acme Web", target: "Acme", stretches: 0, aliases: 1, locale: gb)
            == "Merge Acme Web into Acme? Its 1 alias moves to Acme.")
        #expect(ProjectsCopy.mergeQuestion(source: "Acme Web", target: "Acme", stretches: 1_200, aliases: 0, locale: gb)
            == "Merge Acme Web into Acme? Its 1,200 stretches move to Acme.")
        #expect(ProjectsCopy.mergeQuestion(source: "Acme Web", target: "Acme", stretches: 0, aliases: 0, locale: gb)
            == "Merge Acme Web into Acme? Acme Web becomes another name for Acme.")
    }
}
