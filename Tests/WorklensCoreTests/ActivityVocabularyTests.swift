import Foundation
import Testing
@testable import WorklensCore

@Suite("Activity vocabulary (#50)")
struct ActivityVocabularyTests {
    @Test("19 activities in 6 families, in the issue's order")
    func shape() {
        #expect(ActivityVocabulary.all.count == 19)
        #expect(ActivityVocabulary.families.map(\.key) == [
            "building", "making", "taking_in", "with_people", "running", "everything_else",
        ])
        #expect(ActivityVocabulary.all.map(\.key) == [
            "coding", "reviewing_code", "debugging_ops", "designing",
            "writing", "decks_presenting", "data_analysis", "media_production",
            "research_reading", "learning",
            "meetings", "messaging", "email", "hiring_networking",
            "planning_scheduling", "admin_forms",
            "browsing_social", "break", "switching",
        ])
        #expect(Set(ActivityVocabulary.all.map(\.key)).count == 19)
        let familyKeys = Set(ActivityVocabulary.families.map(\.key))
        #expect(ActivityVocabulary.all.allSatisfy { familyKeys.contains($0.family) })
        #expect(ActivityVocabulary.activities(inFamily: "building").map(\.name) == [
            "Coding", "Reviewing code", "Debugging & ops", "Designing",
        ])
        #expect(ActivityVocabulary.activities(inFamily: "with_people").count == 4)
        #expect(ActivityVocabulary.activities(inFamily: "everything_else").map(\.name) == ["Browsing & social", "Break", "Switching"])
    }

    @Test("lookup by key")
    func lookup() {
        #expect(ActivityVocabulary.activity(key: "data_analysis")?.name == "Data & analysis")
        #expect(ActivityVocabulary.activity(key: "data_analysis")?.family == "making")
        #expect(ActivityVocabulary.isKnown(key: "break"))
        #expect(!ActivityVocabulary.isKnown(key: "chatting_with_ai"))
        #expect(ActivityVocabulary.activity(key: "other") == nil)
    }

    @Test("every task key in the seed is mapped to a known activity or listed as unmapped on purpose")
    func seedCovered() {
        let seed = Taxonomy.seed
        var pairs: [(task: String, app: String?)] = seed.universalTasks.map { ($0.key, nil) }
        for app in seed.apps {
            pairs += app.tasks.map { ($0.key, app.key) }
            for web in app.webApps ?? [] {
                pairs += web.tasks.map { ($0.key, web.key) }
            }
        }
        #expect(pairs.count > 40)
        for (task, app) in pairs {
            if let activity = ActivityVocabulary.activity(forTaskKey: task, appKey: app) {
                #expect(ActivityVocabulary.isKnown(key: activity), "\(task) in \(app ?? "any app") maps to \(activity)")
            } else {
                let dependsOnApp = task == "reviewing"
                #expect(ActivityVocabulary.unmappedTaskKeys.contains(task) || dependsOnApp,
                        "\(task) in \(app ?? "any app") has no activity and is not listed as unmapped")
            }
        }
        // `reviewing` is mapped in every app the seed offers it in.
        for (task, app) in pairs where task == "reviewing" {
            #expect(ActivityVocabulary.activity(forTaskKey: task, appKey: app) != nil, "reviewing in \(app ?? "")")
        }
        // Every unmapped key is one the seed really has, so the list does not rot.
        let seedKeys = Set(pairs.map(\.task))
        #expect(ActivityVocabulary.unmappedTaskKeys.isSubset(of: seedKeys))
    }

    @Test("app-dependent keys follow the app")
    func appDependent() {
        let map = ActivityVocabulary.activity(forTaskKey:appKey:)
        #expect(map("reviewing", "gslides") == "decks_presenting")
        #expect(map("reviewing", "powerpoint") == "decks_presenting")
        #expect(map("reviewing", "figma") == "designing")
        #expect(map("reviewing", "gdocs") == "writing")
        #expect(map("reviewing", "word") == "writing")
        #expect(map("reviewing", nil) == nil)
        #expect(map("reviewing", "somewhere") == nil)
        #expect(map("reviewing_pr", "github") == "reviewing_code")
        #expect(map("reading_code", "github") == "reviewing_code")
        #expect(map("reading_code", "vscode") == "coding")
        #expect(map("searching", "slack") == "messaging")
        #expect(map("searching", "browser") == "research_reading")
        #expect(map("messaging", "linkedin") == "hiring_networking")
        #expect(map("messaging", "whatsapp") == "messaging")
        #expect(map("coding_with_agent", "terminal") == "coding")
        #expect(map("video_call", "zoom") == "meetings")
        #expect(map("triaging", "gmail") == "email")
    }

    @Test("chatting with an AI, other and unknown keys have no fixed activity")
    func unmapped() {
        let map = ActivityVocabulary.activity(forTaskKey:appKey:)
        #expect(map("chatting_with_ai", "claude") == nil)
        #expect(map("chatting_with_ai", "cursor") == nil)
        #expect(map("other", nil) == nil)
        #expect(map("something_new", "slack") == nil)
    }

    @Test("an activity key reads as itself, so new rows map too")
    func activityKeysAreIdentity() {
        for activity in ActivityVocabulary.all {
            #expect(ActivityVocabulary.activity(forTaskKey: activity.key, appKey: nil) == activity.key)
        }
    }
}
