import Foundation
import Testing

@testable import WorklensCore

/// Usage → Data folder → Change… (A11): `DATA_DIR` goes into the `.env` the app reads it from,
/// never into `settings.json`, and the rest of that file is left alone.
@Suite("Data folder change")
struct DataFolderChangeTests {
    private let appSupport = URL(fileURLWithPath: "/Users/x/Library/Application Support/Worklens/.env")
    private let checkout = URL(fileURLWithPath: "/Users/x/src/worklens/.env")

    private func provenance(_ layer: ConfigLayer?) -> ConfigProvenance {
        ConfigProvenance(
            sources: layer.map { ["DATA_DIR": $0] } ?? [:],
            files: [
                .init(layer: .appSupport, url: appSupport, exists: true),
                .init(layer: .cwd, url: checkout, exists: true),
            ]
        )
    }

    @Test("the file that supplies DATA_DIR is the one rewritten; a pinned value is locked")
    func target() {
        #expect(DataFolderChange.target(provenance: provenance(nil), appSupportEnv: appSupport) == .file(appSupport))
        #expect(DataFolderChange.target(provenance: provenance(.appSupport), appSupportEnv: appSupport) == .file(appSupport))
        #expect(DataFolderChange.target(provenance: provenance(.cwd), appSupportEnv: appSupport) == .file(checkout))
        if case .locked = DataFolderChange.target(provenance: provenance(.process), appSupportEnv: appSupport) {} else {
            Issue.record("the process environment outranks every file")
        }
        if case .locked = DataFolderChange.target(provenance: provenance(.explicitFile), appSupportEnv: appSupport) {} else {
            Issue.record("WORKLENS_ENV_FILE pins DATA_DIR for worktrees and tests")
        }
    }

    @Test("the last active line is replaced and everything else is kept")
    func replaces() {
        let text = "GEMINI_API_KEY=k\n# where\nDATA_DIR=/old\nexport DATA_DIR = /older\nLOG_LEVEL=info\n"
        let out = DataFolderChange.rewrite(text, path: "/Users/x/Documents/Daytrace")
        #expect(out == "GEMINI_API_KEY=k\n# where\nDATA_DIR=/old\nDATA_DIR=\"/Users/x/Documents/Daytrace\"\nLOG_LEVEL=info\n")
        #expect(DotEnv.parse(out)["DATA_DIR"] == "/Users/x/Documents/Daytrace")
        #expect(DotEnv.parse(out)["GEMINI_API_KEY"] == "k")
    }

    @Test("a commented example line is used, else a line is added at the end")
    func addsOrUncomments() {
        #expect(DataFolderChange.rewrite("A=1\n# DATA_DIR=~/somewhere\nB=2", path: "/d")
            == "A=1\nDATA_DIR=\"/d\"\nB=2")
        #expect(DataFolderChange.rewrite("A=1\n", path: "/d") == "A=1\nDATA_DIR=\"/d\"\n")
        #expect(DataFolderChange.rewrite("A=1", path: "/d") == "A=1\nDATA_DIR=\"/d\"\n")
        #expect(DataFolderChange.rewrite("", path: "/d") == "DATA_DIR=\"/d\"\n")
        #expect(DataFolderChange.rewrite("# DATA_DIR_OLD=1\n", path: "/d") == "# DATA_DIR_OLD=1\nDATA_DIR=\"/d\"\n")
    }

    @Test("a path with a space, a # or a quote reads back as itself")
    func quoting() {
        for path in ["/Users/x/My Days", "/Users/x/days #2", "/Users/x/a\"b"] {
            #expect(DotEnv.parse(DataFolderChange.rewrite("", path: path))["DATA_DIR"] == path)
        }
    }

    @Test("writing keeps the file's mode, follows a symlink, and creates a private file")
    func writes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dfc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fresh = dir.appendingPathComponent("new/.env")
        try DataFolderChange.write(path: "/d", to: fresh)
        #expect(DotEnv.load(contentsOf: fresh)["DATA_DIR"] == "/d")
        let mode = try FileManager.default.attributesOfItem(atPath: fresh.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)

        let real = dir.appendingPathComponent("real.env")
        try "KEY=v\n".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        let link = dir.appendingPathComponent(".env")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try DataFolderChange.write(path: "/e", to: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(DotEnv.load(contentsOf: real) == ["KEY": "v", "DATA_DIR": "/e"])
        let kept = try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? NSNumber
        #expect(kept?.intValue == 0o640)
    }

    @Test("a folder that will not do says why")
    func problems() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dfc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(DataFolderChange.problem(with: dir, current: URL(fileURLWithPath: "/elsewhere"), probe: .none) == nil)
        #expect(DataFolderChange.problem(with: dir, current: dir) == "Daytrace already keeps your days there.")
        #expect(DataFolderChange.problem(with: dir.appendingPathComponent("missing"), current: dir)
            == "Daytrace can't write to that folder. Choose another.")
        // A synced folder is refused as capture would refuse it; the path alone says so.
        let synced = dir.appendingPathComponent("Library/CloudStorage/Dropbox/Days")
        try FileManager.default.createDirectory(at: synced, withIntermediateDirectories: true)
        #expect(DataFolderChange.problem(with: synced, current: dir, probe: .none)?.hasPrefix("That folder is in Dropbox") == true)
        #expect(DataFolderChange.problem(with: synced, current: dir, allowNonLocal: true, probe: .none) == nil)
    }

    @Test("a folder in your home reads from ~")
    func display() {
        let home = URL(fileURLWithPath: "/Users/x")
        #expect(DataFolderChange.displayPath(URL(fileURLWithPath: "/Users/x/Documents/Daytrace"), home: home) == "~/Documents/Daytrace")
        #expect(DataFolderChange.displayPath(URL(fileURLWithPath: "/Users/xy/d"), home: home) == "/Users/xy/d")
        #expect(DataFolderChange.displayPath(URL(fileURLWithPath: "/Volumes/Data/d"), home: home) == "/Volumes/Data/d")
    }
}
