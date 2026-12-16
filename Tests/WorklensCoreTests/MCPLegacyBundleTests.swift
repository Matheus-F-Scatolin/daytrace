import Foundation
import Testing
@testable import WorklensCore

/// The bundle's rename from Worklens.app to Daytrace.app: an MCP client entry written before it
/// names a binary `scripts/install.sh` has since removed, and the app repoints it.
@Suite("MCP entries from before the bundle's rename")
struct MCPLegacyBundleTests {
    private let executable = "/Applications/Daytrace.app/Contents/MacOS/Worklens"
    private let legacy = "/Applications/Worklens.app/Contents/MacOS/Worklens"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("worklens-mcp-legacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func object(at url: URL) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test("only the same path under the old bundle name counts as this install's old path")
    func legacyPath() {
        #expect(MCPClientConfig.isLegacyPath(legacy, of: executable, identity: .main))
        #expect(!MCPClientConfig.isLegacyPath(executable, of: executable, identity: .main))
        #expect(!MCPClientConfig.isLegacyPath(
            "/Users/someone/Applications/Worklens.app/Contents/MacOS/Worklens",
            of: executable, identity: .main))
        #expect(!MCPClientConfig.isLegacyPath(
            "/Users/someone/src/build/Worklens.app/Contents/MacOS/Worklens",
            of: executable, identity: .main))
        // A binary outside any Daytrace.app has no old twin.
        #expect(!MCPClientConfig.isLegacyPath(legacy, of: "/x/.build/release/Worklens", identity: .main))
        #expect(MCPClientConfig.isLegacyPath(
            "/Applications/Worklens Rehearsal.app/Contents/MacOS/Worklens",
            of: "/Applications/Daytrace Rehearsal.app/Contents/MacOS/Worklens", identity: .rehearsal))
    }

    @Test("an entry on the removed bundle is repointed, keeping its name, arguments and environment")
    func repointsKeepingTheRest() throws {
        let dir = try temporaryDirectory()
        let url = dir.appendingPathComponent("claude_desktop_config.json")
        let renamed: [String: Any] = [
            "command": legacy, "args": ["mcp"], "env": ["WORKLENS_ENV_FILE": "/x/.env"],
        ]
        let other: [String: Any] = ["command": "/usr/bin/true"]
        let original: [String: Any] = [
            "mcpServers": ["my-day": renamed, "other": other],
            "theme": "dark",
        ]
        try JSONSerialization.data(withJSONObject: original).write(to: url)

        let done = try MCPClientConfig.repointLegacyEntry(
            at: url, executable: executable, identity: .main, isExecutable: { _ in false })
        #expect(done?.backup != nil)

        let servers = try #require(try object(at: url)["mcpServers"] as? [String: Any])
        let entry = try #require(servers["my-day"] as? [String: Any])
        #expect(entry["command"] as? String == executable)
        #expect(entry["args"] as? [String] == ["mcp"])
        #expect(entry["env"] as? [String: String] == ["WORKLENS_ENV_FILE": "/x/.env"])
        #expect(servers["worklens"] == nil)
        #expect((servers["other"] as? [String: Any])?["command"] as? String == "/usr/bin/true")
        #expect(try object(at: url)["theme"] as? String == "dark")
    }

    @Test("anything else is left exactly as it is")
    func leavesOthersAlone() throws {
        let dir = try temporaryDirectory()
        let cases: [(String, Bool)] = [
            (executable, false),  // already repointed
            (legacy, true),  // the old bundle is still there: not this rename's leftover
            ("/Users/someone/src/build/Worklens.app/Contents/MacOS/Worklens", false),  // another build
        ]
        for (index, (command, onDisk)) in cases.enumerated() {
            let url = dir.appendingPathComponent("config-\(index).json")
            let entry: [String: Any] = ["command": command, "args": ["mcp"]]
            let data = try JSONSerialization.data(withJSONObject: ["mcpServers": ["worklens": entry]])
            try data.write(to: url)
            let done = try MCPClientConfig.repointLegacyEntry(
                at: url, executable: executable, identity: .main, isExecutable: { _ in onDisk })
            #expect(done == nil, "\(command)")
            #expect(try Data(contentsOf: url) == data, "\(command)")
        }
        let missing = dir.appendingPathComponent("absent.json")
        #expect(try MCPClientConfig.repointLegacyEntry(
            at: missing, executable: executable, identity: .main) == nil)
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test("the real app never claims the rehearsal's entry, under either bundle name")
    func rehearsalStaysApart() {
        #expect(!AppIdentity.main.claimsMCPEntry(
            key: "day", command: "/Applications/Worklens Rehearsal.app/Contents/MacOS/Worklens"))
        #expect(!AppIdentity.main.claimsMCPEntry(
            key: "day", command: "/Applications/Daytrace Rehearsal.app/Contents/MacOS/Worklens"))
        #expect(AppIdentity.main.claimsMCPEntry(key: "day", command: legacy))
        #expect(AppIdentity.rehearsal.claimsMCPEntry(
            key: "day", command: "/Applications/Worklens Rehearsal.app/Contents/MacOS/Worklens"))
        #expect(!AppIdentity.rehearsal.claimsMCPEntry(key: "day", command: legacy))
    }
}
