import Foundation

/// What you were doing, whatever the app (#50): 19 activities in 6 families. #51 offers these to
/// the screenshot model in place of each app's own task list. The per-app task keys stay readable
/// on old rows; `activity(forTaskKey:appKey:)` maps them where the meaning is plain.
///
/// Asking an AI assistant about code is Coding; about a memo, Writing. That depends on the subject,
/// not the app, so `chatting_with_ai` has no fixed activity.
public enum ActivityVocabulary {
    public struct Activity: Sendable, Equatable, Hashable {
        /// Stable identifier, snake_case.
        public let key: String
        /// The name to print.
        public let name: String
        /// The key of the family it belongs to.
        public let family: String

        public init(key: String, name: String, family: String) {
            self.key = key
            self.name = name
            self.family = family
        }
    }

    public struct Family: Sendable, Equatable, Hashable {
        public let key: String
        public let name: String

        public init(key: String, name: String) {
            self.key = key
            self.name = name
        }
    }

    /// The six families, in display order.
    public static let families: [Family] = [
        Family(key: "building", name: "Building"),
        Family(key: "making", name: "Making things"),
        Family(key: "taking_in", name: "Taking in"),
        Family(key: "with_people", name: "With people"),
        Family(key: "running", name: "Running things"),
        Family(key: "everything_else", name: "Everything else"),
    ]

    /// The 19 activities, in display order, family by family.
    public static let all: [Activity] = [
        Activity(key: "coding", name: "Coding", family: "building"),
        Activity(key: "reviewing_code", name: "Reviewing code", family: "building"),
        Activity(key: "debugging_ops", name: "Debugging & ops", family: "building"),
        Activity(key: "designing", name: "Designing", family: "building"),
        Activity(key: "writing", name: "Writing", family: "making"),
        Activity(key: "decks_presenting", name: "Decks & presenting", family: "making"),
        Activity(key: "data_analysis", name: "Data & analysis", family: "making"),
        Activity(key: "media_production", name: "Media production", family: "making"),
        Activity(key: "research_reading", name: "Research & reading", family: "taking_in"),
        Activity(key: "learning", name: "Learning", family: "taking_in"),
        Activity(key: "meetings", name: "Meetings", family: "with_people"),
        Activity(key: "messaging", name: "Messaging", family: "with_people"),
        Activity(key: "email", name: "Email", family: "with_people"),
        Activity(key: "hiring_networking", name: "Hiring & networking", family: "with_people"),
        Activity(key: "planning_scheduling", name: "Planning & scheduling", family: "running"),
        Activity(key: "admin_forms", name: "Admin & forms", family: "running"),
        Activity(key: "browsing_social", name: "Browsing & social", family: "everything_else"),
        Activity(key: "break", name: "Break", family: "everything_else"),
        Activity(key: "switching", name: "Switching", family: "everything_else"),
    ]

    private static let byKey: [String: Activity] = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0) })

    public static func activity(key: String) -> Activity? { byKey[key] }

    public static func isKnown(key: String) -> Bool { byKey[key] != nil }

    public static func activities(inFamily family: String) -> [Activity] { all.filter { $0.family == family } }

    // MARK: Old task keys

    /// The activity an old per-app task key means, or nil when it depends on the subject.
    ///
    /// The map, for every task key in `TaxonomySeed` (an activity key maps to itself):
    /// - Building: `coding`, `coding_with_agent` → coding; `debugging`, `running_commands` →
    ///   debugging_ops; `reviewing_pr` → reviewing_code; `reading_code` → reviewing_code in
    ///   GitHub, coding anywhere else; `designing` → designing.
    /// - Making things: `writing`, `writing_notes`, `logging_notes` → writing; `building_deck` →
    ///   decks_presenting; `building_model`, `data_entry`, `analysis` → data_analysis.
    /// - `reviewing`, by app: Slides, PowerPoint, Keynote → decks_presenting; Figma → designing;
    ///   Docs, Word, Pages → writing; any other app → nil.
    /// - Taking in: `reading`, `researching`, `reading_notes`, `reading_pdf`, `annotating` →
    ///   research_reading; `searching` → messaging in Slack, research_reading anywhere else.
    /// - With people: `video_call`, `huddle`, `in_meeting_notes`, `reviewing_meeting_notes` →
    ///   meetings; `reading_messages`, `writing_messages`, `messaging` → messaging, except
    ///   `messaging` in LinkedIn → hiring_networking; `researching_people` → hiring_networking;
    ///   `reading_email`, `writing_email`, `triaging` → email.
    /// - Running things: `scheduling`, `reviewing_schedule`, `calendar`, `issues`,
    ///   `reading_timeline` → planning_scheduling; `forms_admin`, `configuring`,
    ///   `organizing_files`, `updating_pipeline`, `reviewing_pipeline` → admin_forms.
    /// - Everything else: `social`, `feed` → browsing_social; `music` → break; `switching` →
    ///   switching.
    /// - Unmapped (`unmappedTaskKeys`): `chatting_with_ai` (the subject decides), `video` and
    ///   `watching` (a talk is learning, a show is a break), `browsing_files` (usually on the way
    ///   to something else), and `other`.
    public static func activity(forTaskKey task: String, appKey: String?) -> String? {
        let app = appKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let byApp = appDependent[task] {
            if let app, let mapped = byApp.apps[app] { return mapped }
            return byApp.otherwise
        }
        if let mapped = fixed[task] { return mapped }
        if unmappedTaskKeys.contains(task) { return nil }
        return isKnown(key: task) ? task : nil
    }

    /// Old task keys that map to no activity on purpose: what they were about decides.
    public static let unmappedTaskKeys: Set<String> = [
        "chatting_with_ai", "video", "watching", "browsing_files", "other",
    ]

    private static let fixed: [String: String] = [
        "coding": "coding",
        "coding_with_agent": "coding",
        "debugging": "debugging_ops",
        "running_commands": "debugging_ops",
        "reviewing_pr": "reviewing_code",
        "designing": "designing",
        "writing": "writing",
        "writing_notes": "writing",
        "logging_notes": "writing",
        "building_deck": "decks_presenting",
        "building_model": "data_analysis",
        "data_entry": "data_analysis",
        "analysis": "data_analysis",
        "reading": "research_reading",
        "researching": "research_reading",
        "reading_notes": "research_reading",
        "reading_pdf": "research_reading",
        "annotating": "research_reading",
        "video_call": "meetings",
        "huddle": "meetings",
        "in_meeting_notes": "meetings",
        "reviewing_meeting_notes": "meetings",
        "reading_messages": "messaging",
        "writing_messages": "messaging",
        "researching_people": "hiring_networking",
        "reading_email": "email",
        "writing_email": "email",
        "triaging": "email",
        "scheduling": "planning_scheduling",
        "reviewing_schedule": "planning_scheduling",
        "calendar": "planning_scheduling",
        "issues": "planning_scheduling",
        "reading_timeline": "planning_scheduling",
        "forms_admin": "admin_forms",
        "configuring": "admin_forms",
        "organizing_files": "admin_forms",
        "updating_pipeline": "admin_forms",
        "reviewing_pipeline": "admin_forms",
        "social": "browsing_social",
        "feed": "browsing_social",
        "music": "break",
        "switching": "switching",
    ]

    private struct ByApp {
        let apps: [String: String]
        let otherwise: String?
    }

    private static let appDependent: [String: ByApp] = [
        "reviewing": ByApp(
            apps: [
                "gslides": "decks_presenting", "powerpoint": "decks_presenting", "keynote": "decks_presenting",
                "figma": "designing",
                "gdocs": "writing", "word": "writing", "pages": "writing",
            ],
            otherwise: nil
        ),
        "reading_code": ByApp(apps: ["github": "reviewing_code"], otherwise: "coding"),
        "searching": ByApp(apps: ["slack": "messaging"], otherwise: "research_reading"),
        "messaging": ByApp(apps: ["linkedin": "hiring_networking"], otherwise: "messaging"),
    ]
}
