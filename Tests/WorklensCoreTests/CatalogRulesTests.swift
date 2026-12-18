import Foundation
import Testing
@testable import WorklensCore

private func rule(
    _ kind: CatalogRuleKind, _ match: String, _ target: CatalogRef, negative: Bool = false
) -> CatalogRule {
    CatalogRule(kind: kind, match: match, target: target, negative: negative,
                createdBy: .user, createdAt: "2026-12-01T10:00:00Z")
}

private typealias Input = CatalogRuleMatcher.Input

@Suite("Catalog rule normalization (#50)")
struct CatalogRuleNormalizationTests {
    @Test("title and keyword matches are folded and at least 3 characters")
    func folded() {
        #expect(CatalogRuleMatcher.normalized("  Quarterly   Révïew ", kind: .title) == "quarterly review")
        #expect(CatalogRuleMatcher.normalized("API", kind: .keyword) == "api")
        #expect(CatalogRuleMatcher.normalized("ab", kind: .keyword) == nil)
        #expect(CatalogRuleMatcher.normalized("   ", kind: .title) == nil)
    }

    @Test("an app match is a lowercased key or bundle id with no spaces")
    func app() {
        #expect(CatalogRuleMatcher.normalized(" com.Figma.Desktop ", kind: .app) == "com.figma.desktop")
        #expect(CatalogRuleMatcher.normalized("figma", kind: .app) == "figma")
        #expect(CatalogRuleMatcher.normalized("two words", kind: .app) == nil)
        #expect(CatalogRuleMatcher.normalized("", kind: .app) == nil)
    }

    @Test("url, domain and repo matches use the project rule normalizers")
    func sharedNormalizers() {
        #expect(CatalogRuleMatcher.normalized("https://www.Notion.so/Acme/?x=1", kind: .url) == "notion.so/acme")
        #expect(CatalogRuleMatcher.normalized("bob@WWW.Acme.com", kind: .domain) == "acme.com")
        #expect(CatalogRuleMatcher.normalized("https://github.com/Acme/API.git", kind: .repo) == "acme/api")
        #expect(CatalogRuleMatcher.normalized("not a url", kind: .url) == nil)
        #expect(CatalogRuleMatcher.normalized("localhost", kind: .domain) == nil)
        #expect(CatalogRuleMatcher.normalized("api", kind: .repo) == nil)
    }

    @Test("a stretch is two ISO 8601 instants, the first before the second")
    func stretch() {
        let match = "2026-12-04T09:00:00Z/2026-12-04T10:00:00.500Z"
        #expect(CatalogRuleMatcher.normalized(" \(match) ", kind: .stretch) == match)
        #expect(CatalogRuleMatcher.normalized("2026-12-04T10:00:00Z/2026-12-04T09:00:00Z", kind: .stretch) == nil)
        #expect(CatalogRuleMatcher.normalized("2026-12-04T10:00:00Z/2026-12-04T10:00:00Z", kind: .stretch) == nil)
        #expect(CatalogRuleMatcher.normalized("2026-12-04/2026-12-05", kind: .stretch) == nil)
        #expect(CatalogRuleMatcher.normalized("2026-12-04T09:00:00Z", kind: .stretch) == nil)
    }

    @Test("stretchMatch writes a match that reads back to the same instants")
    func stretchMatchRoundTrips() throws {
        let from = Date(timeIntervalSince1970: 1_796_000_000.25)
        let to = from.addingTimeInterval(3600)
        let match = CatalogRuleMatcher.stretchMatch(from: from, to: to)
        let parsed = try #require(CatalogRuleMatcher.stretch(match))
        #expect(abs(parsed.from.timeIntervalSince(from)) < 0.001)
        #expect(abs(parsed.to.timeIntervalSince(to)) < 0.001)
        #expect(CatalogRuleMatcher.normalized(match, kind: .stretch) == match)
    }

    @Test("stretchMatch widens to whole milliseconds, never narrows")
    func stretchMatchWidens() throws {
        let from = Date(timeIntervalSince1970: 1_766_000_000.0005)
        let to = Date(timeIntervalSince1970: 1_766_000_000.12345)
        let match = CatalogRuleMatcher.stretchMatch(from: from, to: to)
        let parsed = try #require(CatalogRuleMatcher.stretch(match))
        #expect(parsed.from <= from)
        #expect(parsed.to >= to)
        #expect(match == "2025-12-17T19:33:20.000Z/2025-12-17T19:33:20.124Z")
        let matcher = CatalogRuleMatcher(rules: [
            rule(.stretch, match, .project("acme"), negative: true), rule(.app, "figma", .project("acme")),
        ])
        #expect(matcher.hits(Input(appKey: "figma", at: from)).isEmpty)
    }
}

@Suite("Catalog rule matching (#50)")
struct CatalogRuleMatchingTests {
    @Test("a title rule matches a folded substring of the title only")
    func title() {
        let matcher = CatalogRuleMatcher(rules: [rule(.title, "quarterly review", .project("acme"))])
        #expect(matcher.hits(Input(title: "Q4: QUARTERLY Révïew.pdf")).map(\.target) == [.project("acme")])
        #expect(matcher.hits(Input(url: "https://x.com/quarterly review", documentName: "quarterly review")).isEmpty)
    }

    @Test("a keyword rule looks in the title, URL, document name and on-screen text")
    func keyword() {
        let matcher = CatalogRuleMatcher(rules: [rule(.keyword, "riverbend", .entity("org:riverbend"))])
        #expect(!matcher.hits(Input(title: "Riverbend deck")).isEmpty)
        #expect(!matcher.hits(Input(url: "https://drive.google.com/riverbend-memo")).isEmpty)
        #expect(!matcher.hits(Input(documentName: "Notes on RIVERBEND")).isEmpty)
        #expect(!matcher.hits(Input(text: ["unrelated", "Call with Riverbend at 3"])).isEmpty)
        #expect(matcher.hits(Input(title: "River bend", text: ["nothing"])).isEmpty)
    }

    @Test("an app rule matches the app key or the bundle id, any case")
    func app() {
        let matcher = CatalogRuleMatcher(rules: [
            rule(.app, "figma", .project("design")),
            rule(.app, "com.apple.dt.xcode", .project("ios")),
        ])
        #expect(matcher.hits(Input(appKey: "Figma")).map(\.target) == [.project("design")])
        #expect(matcher.hits(Input(bundleID: "com.apple.dt.Xcode")).map(\.target) == [.project("ios")])
        #expect(matcher.hits(Input(appKey: "figjam")).isEmpty)
    }

    @Test("a URL rule matches up to a boundary, never past one")
    func url() {
        let matcher = CatalogRuleMatcher(rules: [rule(.url, "notion.so/acme", .project("acme"))])
        #expect(!matcher.hits(Input(url: "https://www.notion.so/acme")).isEmpty)
        #expect(!matcher.hits(Input(url: "https://notion.so/Acme/plan?x=1")).isEmpty)
        #expect(matcher.hits(Input(url: "https://notion.so/acme-plan")).isEmpty)
        #expect(matcher.hits(Input(url: "https://notion.so/acm")).isEmpty)
        let host = CatalogRuleMatcher(rules: [rule(.url, "acme.com", .project("acme"))])
        #expect(!host.hits(Input(url: "acme.com:8080/x")).isEmpty)
        #expect(host.hits(Input(url: "https://acme.com.br/x")).isEmpty)
    }

    @Test("a domain rule matches the host or anything under it: acme.com, not acme.com.br")
    func domain() {
        let matcher = CatalogRuleMatcher(rules: [rule(.domain, "acme.com", .entity("org:acme"))])
        #expect(!matcher.hits(Input(url: "https://mail.acme.com/inbox")).isEmpty)
        #expect(!matcher.hits(Input(hosts: ["dana@acme.com"])).isEmpty)
        #expect(!matcher.hits(Input(hosts: ["acme.com"])).isEmpty)
        #expect(matcher.hits(Input(url: "https://acme.com.br")).isEmpty)
        #expect(matcher.hits(Input(hosts: ["notacme.com", "acme.com.evil.org"])).isEmpty)
    }

    @Test("a repo rule matches the same owner/repo in any spelling")
    func repo() {
        let matcher = CatalogRuleMatcher(rules: [rule(.repo, "acme/api", .project("acme"))])
        #expect(!matcher.hits(Input(repo: "https://github.com/Acme/API.git")).isEmpty)
        #expect(matcher.hits(Input(repo: "acme/api-v2")).isEmpty)
        #expect(matcher.hits(Input(title: "acme/api")).isEmpty)
    }

    @Test("a stretch rule covers [from, to)")
    func stretch() {
        let from = Date(timeIntervalSince1970: 1_796_000_000)
        let to = from.addingTimeInterval(3600)
        let stretch = rule(.stretch, CatalogRuleMatcher.stretchMatch(from: from, to: to), .project("acme"), negative: true)
        let matcher = CatalogRuleMatcher(rules: [rule(.app, "figma", .project("acme")), stretch])
        #expect(matcher.hits(Input(appKey: "figma", at: from)).isEmpty)
        #expect(matcher.hits(Input(appKey: "figma", at: to.addingTimeInterval(-1))).isEmpty)
        #expect(!matcher.hits(Input(appKey: "figma", at: to)).isEmpty)
        #expect(!matcher.hits(Input(appKey: "figma", at: from.addingTimeInterval(-1))).isEmpty)
        #expect(!matcher.hits(Input(appKey: "figma")).isEmpty)
    }

    @Test("a negative rule suppresses only its own target")
    func negatives() {
        let matcher = CatalogRuleMatcher(rules: [
            rule(.domain, "acme.com", .project("acme")),
            rule(.domain, "acme.com", .entity("org:acme")),
            rule(.keyword, "launch video", .project("acme"), negative: true),
        ])
        let both = Input(url: "https://acme.com/x")
        #expect(Set(matcher.hits(both).map(\.target)) == [.project("acme"), .entity("org:acme")])
        let suppressed = Input(title: "Editing the launch video", url: "https://acme.com/x")
        #expect(matcher.hits(suppressed).map(\.target) == [.entity("org:acme")])
    }

    @Test("a negative rule that does not match suppresses nothing")
    func negativeNotMatching() {
        let matcher = CatalogRuleMatcher(rules: [
            rule(.app, "figma", .project("acme")),
            rule(.app, "sketch", .project("acme"), negative: true),
        ])
        #expect(matcher.hits(Input(appKey: "figma")).map(\.target) == [.project("acme")])
    }

    @Test("hits come most specific first, then by rule id")
    func ordering() {
        let rules = [
            rule(.app, "figma", .project("a")),
            rule(.keyword, "acme", .project("b")),
            rule(.title, "acme deck", .project("c")),
            rule(.domain, "acme.com", .project("d")),
            rule(.url, "acme.com/deck", .project("e")),
            rule(.repo, "acme/deck", .project("f")),
            rule(.keyword, "acme", .project("a")),
        ]
        let input = Input(title: "Acme deck", url: "https://acme.com/deck", appKey: "figma", repo: "acme/deck")
        let expected: [CatalogRef] = [.project("f"), .project("e"), .project("d"), .project("c"),
                                      .project("a"), .project("b"), .project("a")]
        #expect(CatalogRuleMatcher(rules: rules).hits(input).map(\.target) == expected)
        #expect(CatalogRuleMatcher(rules: rules.reversed()).hits(input).map(\.target) == expected)
    }

    @Test("a rule whose match does not normalize is skipped")
    func unusableSkipped() {
        let matcher = CatalogRuleMatcher(rules: [rule(.title, "ab", .project("a"))])
        #expect(matcher.isEmpty)
        #expect(matcher.hits(Input(title: "ab")).isEmpty)
    }

    @Test("a rule pointing at an archived project still hits")
    func archivedTargetHits() {
        let catalog = [ProjectEntry(key: "old", name: "Old thing", status: .archived, archivedOn: "2026-10-01")]
        let rules = [rule(.repo, "acme/old", .project("old")), rule(.title, "old thing", .project("old"))]
        #expect(CatalogRuleMatcher(rules: rules).hits(Input(title: "The Old Thing")).map(\.target) == [.project("old")])
        let projects = ProjectRuleMatcher(catalog: catalog, rules: rules)
        #expect(projects.project(forRepo: "Acme/Old")?.key == "old")
    }
}

@Suite("Catalog rules: blocks and counters (#50)")
struct CatalogRuleBookkeepingTests {
    @Test("a negative keyword rule on the folded name blocks creating that project again")
    func blocks() {
        let rules = [rule(.keyword, "launch video", .project("launch video"), negative: true)]
        #expect(CatalogRuleMatcher.blocks(project: "launch video", name: "Launch  Vídeo", rules: rules))
        #expect(!CatalogRuleMatcher.blocks(project: "other", name: "Launch video", rules: rules))
        #expect(!CatalogRuleMatcher.blocks(project: "launch video", name: "Launch film", rules: rules))
        let positive = [rule(.keyword, "launch video", .project("launch video"))]
        #expect(!CatalogRuleMatcher.blocks(project: "launch video", name: "Launch video", rules: positive))
        let title = [rule(.title, "launch video", .project("launch video"), negative: true)]
        #expect(!CatalogRuleMatcher.blocks(project: "launch video", name: "Launch video", rules: title))
    }

    @Test("a short project name still gets its never-again rule")
    func blocksShortName() {
        let rules = [rule(.keyword, "ai", .project("ai"), negative: true)]
        #expect(CatalogRuleMatcher.blocks(project: "ai", name: "AI", rules: rules))
        // The matcher skips it: two letters are too few to look for on screen.
        let matcher = CatalogRuleMatcher(rules: rules + [rule(.app, "figma", .project("ai"))])
        #expect(matcher.hits(Input(appKey: "figma", text: ["ai"])).map(\.target) == [.project("ai")])
    }

    @Test("recording raises the counters of the named rules by one")
    func recording() {
        let first = rule(.app, "figma", .project("a"))
        var second = rule(.app, "sketch", .project("a"))
        second.agreed = 4
        let third = rule(.app, "xcode", .project("b"))
        let updated = CatalogRuleMatcher.recording(
            [first, second, third], agreed: [first.id, second.id, "nope"], disagreed: [second.id]
        )
        #expect(updated[0].agreed == 1 && updated[0].disagreed == nil)
        #expect(updated[1].agreed == 5 && updated[1].disagreed == 1)
        #expect(updated[2] == third)
        #expect(CatalogRuleMatcher.recording([first], agreed: [], disagreed: []) == [first])
    }
}

@Suite("Project rule matcher with catalog rules (#50)")
struct ProjectRuleMatcherCatalogTests {
    private let catalog = [
        ProjectEntry(key: "acme", name: "Acme", rules: ProjectRules(repos: ["acme/api"])),
        ProjectEntry(key: "beta", name: "Beta"),
        ProjectEntry(key: "house", name: "House", kind: .house),
    ]

    @Test("positive url, domain and repo catalog rules on projects are read")
    func readsCatalogRules() {
        let matcher = ProjectRuleMatcher(catalog: catalog, rules: [
            rule(.url, "notion.so/beta", .project("beta")),
            rule(.domain, "beta.io", .project("beta")),
            rule(.repo, "beta/web", .project("beta")),
        ])
        #expect(matcher.project(forURLs: ["https://notion.so/beta/plan"])?.key == "beta")
        #expect(matcher.project(forHosts: ["app.beta.io"])?.key == "beta")
        #expect(matcher.project(forRepo: "Beta/Web")?.key == "beta")
        #expect(matcher.project(forRepo: "acme/api")?.key == "acme")
    }

    @Test("negative rules, other kinds, entity targets, unknown projects and house domains are not")
    func ignoresTheRest() {
        let matcher = ProjectRuleMatcher(catalog: catalog, rules: [
            rule(.domain, "beta.io", .project("beta"), negative: true),
            rule(.title, "beta plan", .project("beta")),
            rule(.domain, "org.io", .entity("org:beta")),
            rule(.repo, "ghost/repo", .project("ghost")),
            rule(.domain, "house.com", .project("house")),
        ])
        #expect(matcher.isEmpty == false) // acme's own repo rule
        #expect(matcher.project(forHosts: ["beta.io", "org.io", "house.com"]) == nil)
        #expect(matcher.project(forRepo: "ghost/repo") == nil)
    }

    @Test("an older per-project repo rule keeps its claim over a catalog rule")
    func olderRepoWins() {
        let matcher = ProjectRuleMatcher(catalog: catalog, rules: [rule(.repo, "acme/api", .project("beta"))])
        #expect(matcher.project(forRepo: "acme/api")?.key == "acme")
    }

    @Test("the old initializer reads no catalog rules")
    func oldInitUnchanged() {
        #expect(ProjectRuleMatcher(catalog: [ProjectEntry(key: "beta", name: "Beta")]).isEmpty)
    }
}
