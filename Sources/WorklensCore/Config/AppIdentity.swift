import Foundation

/// Which Daytrace this process is: the real app, or the install rehearsal (`make rehearse`).
///
/// The rehearsal is a second app, "Daytrace Rehearsal", that walks through everything a new
/// person does on a fresh Mac (welcome window, Screen Recording prompt, connecting Claude or
/// Codex, real summaries) without touching the real app. Everything that ties an install to
/// this Mac hangs off the values here: the bundle identifier (and with it TCC grants,
/// UserDefaults, notification categories, Launch Services), the Application Support folder
/// (`.env`, `settings.json`, `blocklists.json`, `data/`), the keychain service, the CLI link
/// and the MCP server name an AI client knows it by.
///
/// The identity comes from the running bundle and nothing else: `Bundle.main`'s identifier for
/// the app, and for the CLI run through its symlink, the identifier of the bundle
/// `BundleLayout` resolves the executable into. Never from an environment variable or a `.env`,
/// so no setting can point the real app at the rehearsal's folders or the other way round.
/// `swift run`, the tests and any bundle that is neither are `.main`, exactly as before the
/// rehearsal existed.
public enum AppIdentity: String, Sendable, CaseIterable {
    case main
    case rehearsal

    /// The identity of this process. Resolved once: the bundle a process runs from does not
    /// change under it.
    public static let current: AppIdentity = resolve(
        mainBundleIdentifier: Bundle.main.bundleIdentifier,
        executableBundleIdentifier: BundleLayout.infoDictionary(
            forExecutable: BundleLayout.resolvedExecutableURL()
        )?["CFBundleIdentifier"] as? String
    )

    /// The pure rule behind `current`. `Bundle.main` first (the app), then the bundle the
    /// executable resolves into (the CLI through its symlink, where `Bundle.main` is the
    /// symlink's directory). An identifier that is neither of ours is `.main`.
    public static func resolve(
        mainBundleIdentifier: String?,
        executableBundleIdentifier: String?
    ) -> AppIdentity {
        if let known = AppIdentity(bundleIdentifier: mainBundleIdentifier) { return known }
        if let known = AppIdentity(bundleIdentifier: executableBundleIdentifier) { return known }
        return .main
    }

    /// The identity a bundle identifier names, or nil for anybody else's (and for nil).
    public init?(bundleIdentifier: String?) {
        guard let bundleIdentifier,
              let match = AppIdentity.allCases.first(where: { $0.bundleIdentifier == bundleIdentifier })
        else { return nil }
        self = match
    }

    /// `CFBundleIdentifier` in the bundle's `Info.plist`; `scripts/bundle.sh` writes the
    /// rehearsal's.
    public var bundleIdentifier: String {
        switch self {
        case .main: return "dev.worklens.app"
        case .rehearsal: return "dev.worklens.rehearsal"
        }
    }

    /// The product's name, as the Dock, the menus and the macOS permission prompts show it
    /// (`CFBundleName` and `CFBundleDisplayName`, which `scripts/bundle.sh` writes).
    public var displayName: String {
        switch self {
        case .main: return "Daytrace"
        case .rehearsal: return "Daytrace Rehearsal"
        }
    }

    /// The project's name before it became Daytrace: what the Application Support folder of an
    /// older install is called (`appSupportDir(home:)`), and the bundle it was installed as
    /// (`legacyAppBundleName`). Never shown as the product's name.
    public var legacyName: String {
        switch self {
        case .main: return "Worklens"
        case .rehearsal: return "Worklens Rehearsal"
        }
    }

    /// `Daytrace.app` / `Daytrace Rehearsal.app`, in `build/` and in `/Applications`.
    public var appBundleName: String { displayName + ".app" }

    /// `Daytrace.app` / `Daytrace Rehearsal.app`: what the bundle was called before the rename.
    /// `scripts/install.sh` removes it once the new bundle is in place, and an MCP client entry
    /// that still launches the binary inside it is repointed (`MCPClientConfig.repointLegacyEntry`).
    public var legacyAppBundleName: String { legacyName + ".app" }

    /// The folder a new install makes under `~/Library/Application Support`. The rehearsal, which
    /// only the owner sees, keeps its first name.
    public var appSupportFolderName: String {
        switch self {
        case .main: return displayName
        case .rehearsal: return legacyName
        }
    }

    /// `~/Library/Application Support/<folder>`, for a given home directory.
    ///
    /// A Mac that has the folder under the old name keeps it, even beside one with the new name:
    /// its data, its settings and the checkout it updates from are in there, and nothing moves
    /// them. A link counts even while what it points at is missing, so an unmounted disk never
    /// starts a second, empty history. `scripts/app-identity.sh`, `scripts/bootstrap.sh` and
    /// `scripts/uninstall.sh` apply the same rule.
    public func appSupportDir(home: URL) -> URL {
        let base = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let legacy = base.appendingPathComponent(legacyName, isDirectory: true)
        // `attributesOfItem` does not follow a link, which `fileExists` does.
        if (try? FileManager.default.attributesOfItem(atPath: legacy.path)) != nil { return legacy }
        return base.appendingPathComponent(appSupportFolderName, isDirectory: true)
    }

    /// What every keychain service this identity owns starts with: `dev.worklens.google` for
    /// the real app's Google token, `dev.worklens.rehearsal.google` for the rehearsal's.
    public var keychainServicePrefix: String {
        switch self {
        case .main: return "dev.worklens"
        case .rehearsal: return "dev.worklens.rehearsal"
        }
    }

    /// One keychain service, `<prefix>.<name>`.
    public func keychainService(_ name: String) -> String { "\(keychainServicePrefix).\(name)" }

    /// The command `scripts/install.sh` links onto your `PATH`, and the name the CLI's help
    /// gives itself.
    public var commandName: String {
        switch self {
        case .main: return "daytrace"
        case .rehearsal: return "worklens-rehearsal"
        }
    }

    /// The names the command had before the rename to Daytrace. `scripts/install.sh` links each
    /// beside `commandName`, so scripts and habits that call `worklens` keep working.
    public var legacyCommandNames: [String] {
        switch self {
        case .main: return ["worklens"]
        case .rehearsal: return []
        }
    }

    /// The key under `mcpServers` (and the MCP server's own name) an AI client knows it by.
    public var mcpServerName: String {
        switch self {
        case .main: return "daytrace"
        case .rehearsal: return "worklens-rehearsal"
        }
    }

    /// Keys an older build filed its MCP entry under. Reading finds an entry by these too, and a
    /// Connect moves it to `mcpServerName` (`MCPClientConfig.install`).
    public var legacyMCPServerNames: [String] {
        switch self {
        case .main: return ["worklens"]
        case .rehearsal: return []
        }
    }

    /// Every key that is this identity's by its name alone, the current one first.
    public var knownMCPServerNames: [String] { [mcpServerName] + legacyMCPServerNames }

    /// Whether "Update and restart…" and the auto-update poll exist. The rehearsal is built from
    /// a checkout whose `scripts/update.sh` installs the *real* app, so it never updates itself:
    /// running `make rehearse` again is how it gets a newer build.
    public var updatesInPlace: Bool { self == .main }

    /// Whether an MCP client entry launching `command` is this identity's own, so a renamed entry
    /// can still be found. The real app keeps its old rule, any binary called `Worklens`, minus
    /// the rehearsal's bundle; the rehearsal accepts only a command inside its own bundle. Neither
    /// ever claims the other's key, so connecting the rehearsal never repoints the real entry.
    public func claimsMCPEntry(key: String, command: String?) -> Bool {
        guard let command else { return false }
        if AppIdentity.allCases.contains(where: { $0 != self && $0.knownMCPServerNames.contains(key) }) {
            return false
        }
        switch self {
        case .main:
            let rehearsal = AppIdentity.rehearsal
            return command.hasSuffix("/Worklens")
                && !command.contains("/\(rehearsal.appBundleName)/")
                && !command.contains("/\(rehearsal.legacyAppBundleName)/")
        case .rehearsal:
            return command.hasSuffix("/\(appBundleName)/Contents/MacOS/Worklens")
                || command.hasSuffix("/\(legacyAppBundleName)/Contents/MacOS/Worklens")
        }
    }

    /// True when `dataDir` is the real app's Application Support folder, under either name, or
    /// anything inside it, which the rehearsal refuses to open whatever a `.env` says. Always false for `.main`.
    public func refusesDataDir(_ dataDir: URL, home: URL) -> Bool {
        guard self == .rehearsal else { return false }
        let base = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let real = [AppIdentity.main.appSupportFolderName, AppIdentity.main.legacyName].map {
            base.appendingPathComponent($0, isDirectory: true).standardizedFileURL.path
        }
        let candidates = [
            dataDir.standardizedFileURL.path,
            dataDir.standardizedFileURL.resolvingSymlinksInPath().path,
        ]
        return candidates.contains { path in
            real.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
    }
}
