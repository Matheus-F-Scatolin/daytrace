import Foundation
import Testing
@testable import WorklensCore

private func schemaTempDir() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("worklens-schema-v4-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A schema v3 file in the shape of a real one: a save counter well past 1, apps, universal tasks,
/// projects with kinds, aliases, domains and rules, ignored domains, and no `schema_version`.
/// Written the way `Taxonomy.encoder()` writes, so re-encoding it can be compared byte for byte.
private let v3File = """
{
  "apps" : [
    {
      "bundle_ids" : [
        "com.microsoft.VSCode"
      ],
      "category" : "development",
      "key" : "vscode",
      "name" : "VS Code",
      "tasks" : [
        {
          "description" : "Writing or editing code",
          "key" : "coding"
        },
        {
          "aliases" : [
            "fixing_bugs"
          ],
          "description" : "Stepping through a failure",
          "key" : "debugging"
        }
      ]
    },
    {
      "bundle_ids" : [
        "com.google.Chrome"
      ],
      "category" : "browsing",
      "key" : "browser",
      "name" : "Browser",
      "tasks" : [
        {
          "description" : "Reading a page",
          "key" : "reading"
        }
      ],
      "web_apps" : [
        {
          "category" : "development",
          "key" : "github",
          "name" : "GitHub",
          "tasks" : [
            {
              "description" : "Reviewing a pull request",
              "key" : "reviewing_pr"
            }
          ],
          "url_patterns" : [
            "github.com"
          ]
        }
      ]
    }
  ],
  "ignored_domains" : [
    "gmail.com"
  ],
  "projects" : [
    {
      "domains" : [
        "riverbend.com"
      ],
      "key" : "riverbend capital",
      "kind" : "house",
      "name" : "Riverbend Capital"
    },
    {
      "aliases" : [
        "Daytrace app",
        "worklens"
      ],
      "key" : "daytrace",
      "kind" : "side",
      "name" : "Daytrace",
      "rules" : {
        "repos" : [
          "acme/daytrace"
        ],
        "url_prefixes" : [
          "notion.so/daytrace"
        ]
      }
    },
    {
      "domains" : [
        "acme.com"
      ],
      "key" : "company:acme.com",
      "kind" : "company",
      "name" : "Acme"
    }
  ],
  "universal_tasks" : [
    {
      "description" : "Nothing else fits",
      "key" : "other"
    },
    {
      "description" : "Moving between apps",
      "key" : "switching"
    }
  ],
  "version" : 71
}
"""

/// A valid v4 taxonomy with every new field filled in.
private func fullV4() -> Taxonomy {
    var taxonomy = try! Taxonomy.decode(Data(v3File.utf8)) // swiftlint:disable:this force_try
    taxonomy.schemaVersion = 4
    taxonomy.groups = ProjectGroup.presets + [
        ProjectGroup(key: "hackathons", name: "Hackathons", enabled: true, createdBy: .curator),
    ]
    taxonomy.projects = taxonomy.projectList.map { project in
        var project = project
        switch project.key {
        case "riverbend capital":
            project.group = ProjectGroup.workKey
            project.status = .active
            project.createdBy = .migration
            project.lastSeen = "2026-12-17"
            project.heat = 4.25
        case "daytrace":
            project.group = ProjectGroup.sideKey
            project.status = .cooling
            project.recurring = false
            project.createdBy = .learner
            project.about = "A menu-bar timeline of your own day"
            project.revivedOn = "2026-12-01"
            project.lastSeen = "2026-12-10"
            project.heat = 0.75
        default:
            project.group = "hackathons"
            project.status = .archived
            project.recurring = true
            project.endsOn = "2026-11-30"
            project.createdBy = .agent("Claude Code")
            project.archivedOn = "2026-12-02"
        }
        return project
    }
    taxonomy.entities = [
        CatalogEntity(
            key: "org:acme", kind: .organisation, name: "Acme", spellings: ["ACME Inc"], domains: ["acme.com"],
            website: "https://acme.com", whoToYou: "A client", whoToYouBy: .curator,
            notes: "Renewal in March", notesPrivate: true, firstSeen: "2026-10-01", lastSeen: "2026-12-15",
            status: .active, createdBy: .curator
        ),
        CatalogEntity(
            key: "person:dana lee", kind: .person, name: "Dana Lee", emails: ["dana@acme.com"],
            handles: ["@dana"], organisation: "org:acme", role: "Product lead", firstSeen: "2026-10-02",
            lastSeen: "2026-11-01", status: .dormant, createdBy: .agent("codex")
        ),
    ]
    taxonomy.catalogRules = [
        CatalogRule(kind: .repo, match: "acme/api", target: .project("company:acme.com"),
                    createdBy: .user, createdAt: "2026-12-01T10:00:00Z", agreed: 3, disagreed: 1),
        CatalogRule(kind: .title, match: "quarterly review", target: .entity("org:acme"),
                    createdBy: .curator, createdAt: "2026-12-02T10:00:00Z"),
        CatalogRule(kind: .keyword, match: "launch video", target: .project("launch video"), negative: true,
                    createdBy: .user, createdAt: "2026-12-03T10:00:00Z"),
        CatalogRule(kind: .stretch, match: "2026-12-04T09:00:00Z/2026-12-04T10:00:00Z",
                    target: .project("daytrace"), negative: true,
                    createdBy: .user, createdAt: "2026-12-05T10:00:00Z"),
    ]
    taxonomy.neverMerge = [NeverMergePair("daytrace", "company:acme.com", createdBy: .user, createdAt: "2026-12-06T10:00:00Z")]
    taxonomy.forgottenEntities = ["old friend"]
    return taxonomy
}

@Suite("Taxonomy schema v4 (#50)")
struct TaxonomySchemaV4Tests {
    @Test("a v3 file decodes with every new field nil and re-encodes byte for byte")
    func v3ReadsUnchanged() throws {
        let taxonomy = try Taxonomy.decode(Data(v3File.utf8))
        #expect(taxonomy.version == 71)
        #expect(taxonomy.schemaVersion == nil)
        #expect(taxonomy.groups == nil)
        #expect(taxonomy.entities == nil)
        #expect(taxonomy.catalogRules == nil)
        #expect(taxonomy.neverMerge == nil)
        #expect(taxonomy.forgottenEntities == nil)
        for project in taxonomy.projectList {
            #expect(project.group == nil && project.status == nil && project.recurring == nil)
            #expect(project.endsOn == nil && project.createdBy == nil && project.about == nil)
            #expect(project.archivedOn == nil && project.revivedOn == nil && project.lastSeen == nil && project.heat == nil)
        }
        #expect(taxonomy.groupList == ProjectGroup.presets)
        #expect(taxonomy.validationProblems() == [])
        let encoded = String(decoding: try Taxonomy.encoder().encode(taxonomy), as: UTF8.self)
        #expect(encoded == v3File)
    }

    @Test("save stamps schema_version 4 and writes the eight preset groups in order")
    func saveWritesV4() throws {
        let dir = schemaTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaxonomyStore(dataDir: dir)
        try store.save(try Taxonomy.decode(Data(v3File.utf8)))

        let data = try Data(contentsOf: dir.appendingPathComponent("taxonomy.json"))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"schema_version\" : 4"))
        let saved = try Taxonomy.decode(data)
        #expect(saved.schemaVersion == Taxonomy.currentSchemaVersion)
        #expect(saved.version == 72)
        #expect(saved.groups == ProjectGroup.presets)
        #expect(saved.groups?.map(\.key) == [
            "work", "side", "studies", "personal", "research", "career", "community", "open_source",
        ])
        #expect(saved.groups?.map(\.enabled) == [true, true, true, true, false, false, false, false])
        #expect(saved.projects == (try Taxonomy.decode(Data(v3File.utf8))).projects)
    }

    @Test("save keeps groups somebody added instead of resetting to the presets")
    func saveKeepsGroups() throws {
        let dir = schemaTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaxonomyStore(dataDir: dir)
        let full = fullV4()
        try store.save(full)
        let saved = try Taxonomy.decode(Data(contentsOf: dir.appendingPathComponent("taxonomy.json")))
        #expect(saved.groups == full.groups)
    }

    @Test("a v4 file with every new field round-trips and validates")
    func v4RoundTrips() throws {
        let full = fullV4()
        #expect(full.validationProblems() == [])
        let data = try Taxonomy.encoder().encode(full)
        let text = String(decoding: data, as: UTF8.self)
        for key in ["\"schema_version\"", "\"groups\"", "\"entities\"", "\"catalog_rules\"", "\"never_merge\"",
                    "\"forgotten_entities\"", "\"ends_on\"", "\"archived_on\"", "\"revived_on\"", "\"last_seen\"",
                    "\"created_by\"", "\"who_to_you\"", "\"notes_private\"", "\"agent:Claude Code\""] {
            #expect(text.contains(key), "missing \(key)")
        }
        let decoded = try Taxonomy.decode(data)
        #expect(decoded == full)
        #expect(try Taxonomy.encoder().encode(decoded) == data)
    }
}

@Suite("Taxonomy schema v4 validation (#50)")
struct TaxonomySchemaV4ValidationTests {
    private func problems(_ change: (inout Taxonomy) -> Void) -> [String] {
        var taxonomy = fullV4()
        change(&taxonomy)
        return taxonomy.validationProblems()
    }

    private func expectProblem(_ fragment: String, _ change: (inout Taxonomy) -> Void) {
        let found = problems(change)
        #expect(found.contains { $0.contains(fragment) }, "expected a problem with \(fragment), got \(found)")
    }

    @Test("groups need a key, a name and a key of their own")
    func groups() {
        expectProblem("a group has an empty key") { $0.groups?.append(ProjectGroup(key: "", name: "Blank", enabled: true)) }
        expectProblem("group \"x\" has an empty name") { $0.groups?.append(ProjectGroup(key: "x", name: " ", enabled: true)) }
        expectProblem("duplicate group key \"work\"") {
            $0.groups?.append(ProjectGroup(key: "work", name: "Work again", enabled: true))
        }
    }

    @Test("a project's group must exist")
    func projectGroup() {
        expectProblem("is in group \"nowhere\"") { $0.projects?[0].group = "nowhere" }
        // With no groups written yet, the presets count.
        var taxonomy = fullV4()
        taxonomy.groups = nil
        taxonomy.projects = taxonomy.projectList.map { var p = $0; p.group = ProjectGroup.studiesKey; return p }
        #expect(taxonomy.validationProblems() == [])
    }

    @Test("project days must be real YYYY-MM-DD days")
    func projectDays() {
        expectProblem("ends_on \"2026-13-01\"") { $0.projects?[0].endsOn = "2026-13-01" }
        expectProblem("archived_on \"yesterday\"") { $0.projects?[0].archivedOn = "yesterday" }
        expectProblem("revived_on \"2026-2-3\"") { $0.projects?[0].revivedOn = "2026-2-3" }
        expectProblem("last_seen \"2026-02-30\"") { $0.projects?[0].lastSeen = "2026-02-30" }
        // A day some zones skip at midnight for daylight saving is still a day.
        #expect(problems { $0.projects?[0].endsOn = "2018-11-04" } == [])
    }

    @Test("entities need a name and a key of their own, and real days")
    func entities() {
        expectProblem("entity #3 has the same key as an earlier entity") {
            $0.entities?.append(CatalogEntity(key: "org:acme", kind: .organisation, name: "Acme twice"))
        }
        expectProblem("entity #3 has an empty name") {
            $0.entities?.append(CatalogEntity(key: "org:blank", kind: .organisation, name: ""))
        }
        expectProblem("entity #3 has an empty key") {
            $0.entities?.append(CatalogEntity(key: "", kind: .person, name: "Nobody"))
        }
        expectProblem("entity #1 has a first_seen that is not a YYYY-MM-DD day") { $0.entities?[0].firstSeen = "12/01/2026" }
    }

    @Test("a person's organisation must be an organisation")
    func personOrganisation() {
        expectProblem("entity #2 is with an organisation the catalog does not have") { $0.entities?[1].organisation = "org:missing" }
        expectProblem("entity #2 is with an organisation the catalog does not have") { $0.entities?[1].organisation = "person:dana lee" }
    }

    @Test("a positive rule's target must exist; a negative one may name anything")
    func ruleTargets() {
        expectProblem("rule #5 points at a missing project") {
            $0.catalogRules?.append(CatalogRule(kind: .app, match: "figma", target: .project("ghost"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("rule #5 points at a missing entity") {
            $0.catalogRules?.append(CatalogRule(kind: .app, match: "figma", target: .entity("org:ghost"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("rule #5 points at a missing group") {
            $0.catalogRules?.append(CatalogRule(kind: .app, match: "figma", target: .group("ghost"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        #expect(problems {
            $0.catalogRules?.append(CatalogRule(kind: .app, match: "figma", target: .project("ghost"), negative: true,
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        } == [])
        #expect(problems {
            $0.catalogRules?.append(CatalogRule(kind: .app, match: "figma", target: .group("studies"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        } == [])
    }

    @Test("rule ids are unique and match their fields")
    func ruleIDs() {
        expectProblem("rule #5 has the same id as an earlier rule") { let first = $0.catalogRuleList[0]; $0.catalogRules?.append(first) }
        expectProblem("should have the id") { $0.catalogRules?[0].id = "repo:acme/api->project:daytrace" }
        expectProblem("should have the id") { $0.catalogRules?[2].negative = nil }
    }

    @Test("a rule's match must make sense for its kind")
    func ruleMatches() {
        let cases: [(CatalogRuleKind, String)] = [
            (.title, "ab"), (.keyword, "  "), (.app, "two words"), (.url, "not a url"),
            (.domain, "localhost"), (.repo, "widgets"), (.stretch, "2026-12-04T10:00:00Z/2026-12-04T09:00:00Z"),
        ]
        for (kind, match) in cases {
            expectProblem("unusable \(kind.rawValue)") {
                $0.catalogRules?.append(CatalogRule(kind: kind, match: match, target: .project("daytrace"), negative: true,
                                                    createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
            }
        }
    }

    @Test("a rule's match is stored normalized, so one rule has one id")
    func ruleMatchCanonical() {
        expectProblem("rule #5 has a domain match that is not stored normalized") {
            $0.catalogRules?.append(CatalogRule(kind: .domain, match: "Acme.com", target: .project("daytrace"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("rule #5 has a title match that is not stored normalized") {
            $0.catalogRules?.append(CatalogRule(kind: .title, match: "Quarterly Review", target: .project("daytrace"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        #expect(problems {
            $0.catalogRules?.append(CatalogRule(kind: .domain, match: "acme.com", target: .project("daytrace"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        } == [])
    }

    @Test("undoing the creation of a short-named project stores a valid never-again rule")
    func shortNeverAgain() {
        #expect(problems {
            $0.catalogRules?.append(CatalogRule(kind: .keyword, match: "ai", target: .project("ai"), negative: true,
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        } == [])
        // Only a negative keyword rule on a project gets the shorter minimum.
        expectProblem("unusable keyword") {
            $0.catalogRules?.append(CatalogRule(kind: .keyword, match: "ai", target: .project("daytrace"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("unusable keyword") {
            $0.catalogRules?.append(CatalogRule(kind: .keyword, match: "ai", target: .entity("org:acme"), negative: true,
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("not stored normalized") {
            $0.catalogRules?.append(CatalogRule(kind: .keyword, match: "AI", target: .project("ai"), negative: true,
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
    }

    @Test("problems name entities and rules by position, never by key or match")
    func problemsHideKeysAndMatches() {
        let found = problems {
            $0.entities?[1].organisation = "org:missing"
            $0.entities?.append(CatalogEntity(key: "person:dana lee", kind: .person, name: "Dana again"))
            $0.catalogRules?.append(CatalogRule(kind: .url, match: "https://secret.example.com/doc", target: .project("ghost"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        #expect(found.count >= 3)
        for problem in found {
            for secret in ["dana", "org:missing", "secret.example", "ghost"] {
                #expect(!problem.contains(secret), "\(problem) names \(secret)")
            }
        }
    }

    @Test("a stretch rule is only ever negative")
    func stretchIsNegative() {
        expectProblem("is a stretch rule but not a negative one") {
            $0.catalogRules?.append(CatalogRule(kind: .stretch, match: "2026-12-04T09:00:00Z/2026-12-04T10:00:00Z",
                                                target: .project("daytrace"),
                                                createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
    }

    @Test("a never-merge pair names two different keys")
    func neverMerge() {
        expectProblem("never-merge pair #2 names the same key twice") {
            $0.neverMerge?.append(NeverMergePair("daytrace", "daytrace", createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
        expectProblem("never-merge pair #2 has an empty key") {
            $0.neverMerge?.append(NeverMergePair("", "daytrace", createdBy: .user, createdAt: "2026-12-01T00:00:00Z"))
        }
    }

    @Test("every older project check still runs")
    func olderChecksKept() {
        expectProblem("more than one house project") { $0.projects?[1].kind = .house }
        expectProblem("duplicate project key") { let first = $0.projectList[0]; $0.projects?.append(first) }
    }
}
