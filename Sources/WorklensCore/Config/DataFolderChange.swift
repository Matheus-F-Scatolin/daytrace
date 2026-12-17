import Foundation

/// Usage → Data folder → **Change…** (A11): writing `DATA_DIR` where the app reads it.
///
/// `DATA_DIR` never goes to `settings.json` (#34: worktrees, tests and `make install-env` pin it
/// with `WORKLENS_ENV_FILE`, and a file the GUI rewrites must not outrank that), so the folder you
/// pick goes into the `.env` that supplies it now. The App Support `.env` outranks a checkout's,
/// so a value that came from the checkout's file is rewritten there only when nothing above it
/// set one; anything else goes to the App Support file. A value from the process environment or
/// from `WORKLENS_ENV_FILE` is locked: no file Daytrace writes would win over it.
public enum DataFolderChange {
    public enum Target: Equatable, Sendable {
        /// The `.env` to rewrite.
        case file(URL)
        /// Why the folder cannot be changed from Settings (`SettingsCopy.lockNote`).
        case locked(String)
    }

    /// Where the new `DATA_DIR` line goes, given what supplied the current one.
    public static func target(provenance: ConfigProvenance, appSupportEnv: URL) -> Target {
        let source = provenance.source(of: "DATA_DIR")
        if let lock = SettingsCopy.lockNote(source) { return .locked(lock) }
        if source == .cwd, let file = provenance.files.first(where: { $0.layer == .cwd })?.url {
            return .file(file)
        }
        return .file(provenance.files.first(where: { $0.layer == .appSupport })?.url ?? appSupportEnv)
    }

    /// `text` with `DATA_DIR` set to `path`: the last active `DATA_DIR=` line is replaced, else the
    /// last commented-out one (`# DATA_DIR=…`, as `.env.example` ships it), else a line is added
    /// at the end. Every other line, comments and blank lines included, is kept as it was.
    public static func rewrite(_ text: String, path: String) -> String {
        let line = "DATA_DIR=\(quoted(path))"
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if let index = lines.lastIndex(where: { key(of: $0) == "DATA_DIR" }) {
            lines[index] = line
        } else if let index = lines.lastIndex(where: { commentedKey(of: $0) == "DATA_DIR" }) {
            lines[index] = line
        } else {
            if let last = lines.last, last.isEmpty { lines.removeLast() }
            lines.append(line)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Writes the new `DATA_DIR` into `file`, creating it (mode 0600, like every `.env` here) when
    /// it does not exist. Follows a symlinked `.env` to the file behind it, and keeps that file's
    /// permissions: it may hold an API key.
    public static func write(path: String, to file: URL, fileManager: FileManager = .default) throws {
        let target = file.resolvingSymlinksInPath()
        let existing = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let permissions = (try? fileManager.attributesOfItem(atPath: target.path))?[.posixPermissions] as? NSNumber
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(rewrite(existing, path: path).utf8).write(to: target, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: permissions ?? NSNumber(value: 0o600)], ofItemAtPath: target.path)
    }

    /// Why `folder` will not do, or nil when Daytrace can keep its days there. A synced folder or
    /// a network share is refused here, as capture would refuse it (`DataDirLocation`), unless
    /// `ALLOW_NONLOCAL_DATA_DIR` is on.
    public static func problem(
        with folder: URL, current: URL, allowNonLocal: Bool = false,
        probe: DataDirLocation.Probe = .live, fileManager: FileManager = .default
    ) -> String? {
        if folder.standardizedFileURL.path == current.standardizedFileURL.path {
            return L10n.string("Daytrace already keeps your days there.")
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              fileManager.isWritableFile(atPath: folder.path)
        else {
            return L10n.string("Daytrace can't write to that folder. Choose another.")
        }
        if !allowNonLocal, let location = DataDirLocation.check(folder, probe: probe) {
            return L10n.format(
                "That folder is in %@, which can hand Daytrace a half-written database. Choose one on this Mac's own disk.",
                location.provider)
        }
        return nil
    }

    /// `~/Documents/Daytrace` for a folder in your home, the full path otherwise.
    public static func displayPath(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let path = folder.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }

    // MARK: Copy

    /// The toast once the new folder works.
    public static func changed(_ folder: URL) -> String {
        L10n.format("Daytrace now keeps your days in %@.", displayPath(folder))
    }

    /// The folder picker's message: what changing it does to the days you already have.
    public static var panelMessage: String {
        L10n.string("Choose the folder Daytrace keeps your days in. A new history starts there; the days you have stay in the old folder.")
    }

    public static var panelPrompt: String { L10n.string("Use this folder") }

    /// The storage fault's one sentence, and its two buttons (A11).
    public static var faultTitle: String { L10n.string("Daytrace can't write to its data folder.") }
    public static var faultDetail: String {
        L10n.string("Nothing is being captured until Daytrace has a folder it can write to.")
    }
    public static var chooseFolder: String { L10n.string("Choose a folder") }

    // MARK: Parsing

    private static func key(of line: String) -> String? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#") else { return nil }
        if trimmed.hasPrefix("export ") { trimmed = String(trimmed.dropFirst("export ".count)) }
        guard let split = trimmed.firstIndex(of: "=") else { return nil }
        return trimmed[..<split].trimmingCharacters(in: .whitespaces)
    }

    private static func commentedKey(of line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        return key(of: String(trimmed.drop(while: { $0 == "#" || $0 == " " })))
    }

    /// Double quotes, which `DotEnv` strips and which keep a space or a `#` in the path; single
    /// quotes for the rare path with a double quote in it.
    private static func quoted(_ path: String) -> String {
        path.contains("\"") ? "'\(path)'" : "\"\(path)\""
    }
}
