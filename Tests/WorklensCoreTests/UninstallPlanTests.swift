import Foundation
import Testing
@testable import WorklensCore

@Suite("Uninstall from the app (H9)")
struct UninstallPlanTests {
    let home = "/Users/you"

    @Test("the script's list becomes one row per kind, app first, source last, data apart")
    func parse() {
        let output = [
            "running",
            "mcp\tClaude Desktop\tworklens\tclosed",
            "mcp\tCodex\tworklens\tclosed",
            "permissions",
            "google",
            "cert\tWorklens Dev",
            "app\t/Applications/Daytrace.app",
            "prefs",
            "command\t/Users/you/.local/bin/daytrace",
            "command\t/Users/you/.local/bin/worklens",
            "source\t/Users/you/Library/Application Support/Worklens/src",
            "data\t/Users/you/Library/Application Support/Worklens\t3355443",
        ].joined(separator: "\n") + "\n"
        let plan = UninstallPlan.parse(output, home: home)
        #expect(plan.items.map(\.kind) == [.app, .cert, .mcp, .permissions, .google, .prefs, .command, .source])
        #expect(plan.items[0].title == "Daytrace" && plan.items[0].detail == "/Applications/Daytrace.app")
        #expect(plan.items[1].detail == "“Worklens Dev”, its key and its trust setting")
        #expect(plan.items[2].title == "The entries in Claude Desktop and Codex")
        #expect(plan.items[6].title == "The daytrace command")
        #expect(plan.items[6].detail.contains("~/.local/bin/daytrace"))
        #expect(plan.items[6].detail.contains("~/.local/bin/worklens"))
        #expect(plan.data?.path == "/Users/you/Library/Application Support/Worklens")
        #expect(plan.data?.kilobytes == 3_355_443)
        #expect(!plan.claudeDesktopOpen)
        #expect(!plan.isEmpty)
    }

    @Test("Claude Desktop open is noted; unknown and empty lines are skipped")
    func odd() {
        let plan = UninstallPlan.parse("mcp\tClaude Desktop\tworklens\topen\n\nkeep-source\t/x\tit has changes\nsomething-new\tx\n")
        #expect(plan.claudeDesktopOpen)
        #expect(plan.items.map(\.kind) == [.mcp])
        #expect(plan.items[0].title == "The entry in Claude Desktop")
        #expect(plan.data == nil)
    }

    @Test("nothing left but the data is an empty plan with data")
    func onlyData() {
        let plan = UninstallPlan.parse("data\t/Users/you/Library/Application Support/Worklens\t12\n", home: home)
        #expect(plan.isEmpty)
        #expect(plan.data?.kilobytes == 12)
    }

    @Test("the data checkbox says the size and the days")
    func dataLine() {
        let line = UninstallPlan.dataLine(kilobytes: 3_355_443, days: 41)
        #expect(line.hasSuffix(" · 41 days of screenshots and summaries"))
        #expect(UninstallPlan.dataLine(kilobytes: 1024, days: 1).hasSuffix("1 day of screenshots and summaries"))
        #expect(!UninstallPlan.dataLine(kilobytes: 1024, days: nil).contains("days"))
    }

    @Test("the ticked checkbox says what goes and that it is for good, and never says 0 days")
    func warning() {
        #expect(UninstallPlan.deleteDataWarning(days: 110)
            == "110 days of screenshots, summaries and settings go too. This cannot be undone.")
        #expect(UninstallPlan.deleteDataWarning(days: 1).hasPrefix("1 day of screenshots"))
        for days in [0, nil] as [Int?] {
            #expect(UninstallPlan.deleteDataWarning(days: days)
                == "Your screenshots, summaries and settings go too. This cannot be undone.")
        }
    }

    @Test("a path in the home folder reads with a tilde, and nothing else does")
    func tilde() {
        #expect(UninstallPlan.tilde("/Users/you/.local/bin/worklens", home: home) == "~/.local/bin/worklens")
        #expect(UninstallPlan.tilde("/Users/youth/x", home: home) == "/Users/youth/x")
        #expect(UninstallPlan.tilde("/usr/local/bin/worklens", home: home) == "/usr/local/bin/worklens")
        #expect(UninstallPlan.tilde("/x", home: "/") == "/x")
    }
}
