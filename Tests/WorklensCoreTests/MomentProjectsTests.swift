import Foundation
import Testing

@testable import WorklensCore

/// UX 25: the project on each row of the detail window, and the menu that moves it.
@Suite("Detail window: a moment's project")
struct MomentProjectsTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let nine = Date(timeIntervalSince1970: 1_797_066_000)

    private func at(_ minutes: Int) -> Date { nine.addingTimeInterval(TimeInterval(minutes) * 60) }

    private func taxonomy() -> Taxonomy {
        var taxonomy = Taxonomy(version: 1, apps: [], universalTasks: [])
        taxonomy.projects = [
            ProjectEntry(key: "harbor", name: "Harbor", group: "work"),
            ProjectEntry(key: "acme", name: "Acme", kind: .house, group: "work"),
            ProjectEntry(key: "garden", name: "Garden"),
        ]
        taxonomy.groups = [ProjectGroup(key: "work", name: "Work", enabled: true)]
        return taxonomy
    }

    @Test("the menu lists projects under their group, the general time by its name, then none")
    func menu() {
        let menu = MomentProjectMenu(ProjectsTree.build(taxonomy(), showQuiet: false, today: "2026-12-12"))
        #expect(menu.choices.map(\.name) == ["Work · general", "Harbor", "Garden", "No project"])
        #expect(menu.choices.map(\.heading) == ["Work", nil, "No group", nil])
        #expect(menu.chosen(.init(key: "group:work", name: "Work · general")) == 0)
        #expect(menu.chosen(.init(key: "harbor", name: "Harbor")) == 1)
        #expect(menu.chosen(nil) == 3)
        #expect(menu.chosen(.init(key: "gone", name: "Gone")) == nil)
    }

    @Test("the toast says the time and where it went, or what it left")
    func toast() {
        let menu = MomentProjectMenu(ProjectsTree.build(taxonomy(), showQuiet: false, today: "2026-12-12"))
        #expect(MomentProjectCopy.moved(
            from: at(310), to: at(350), into: menu.choices[1], outOf: nil, timeZone: utc
        ) == "Moved 14:10-14:50 to Harbor")
        #expect(MomentProjectCopy.moved(
            from: at(310), to: at(350), into: menu.choices[3], outOf: "Harbor", timeZone: utc
        ) == "Moved 14:10-14:50 out of Harbor")
    }
}
