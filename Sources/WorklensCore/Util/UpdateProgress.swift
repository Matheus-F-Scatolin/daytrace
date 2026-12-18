import Foundation

/// How far `scripts/update.sh` has got, read from the one-line state file it keeps beside its log
/// (H5).
///
/// "Update and restart…" used to start the script and then say nothing for a minute and a half:
/// the build printed only into `build/update.log`, and the first sign of life was the menu-bar
/// icon vanishing. The script now writes its stage to `build/update-state` — `pulling`,
/// `packages`, `compiling 62`, `installing`, `done` or `failed 1` — and the app reads that file
/// once a second for the popover, the menu row and the busy glyph.
public struct UpdateProgress: Equatable, Sendable {
    public enum Stage: String, Sendable, Equatable, CaseIterable {
        /// `git pull`, and SwiftPM fetching packages: the first tenth.
        case pulling
        /// The release build. Its percentage is `scripts/build-progress.sh`'s, measured in time
        /// against the last build's, so it moves while a long link step prints nothing.
        case compiling
        /// Bundle, sign, copy into place. The app is quit at the start of this stage.
        case installing
        /// The new build is running.
        case done
        /// A step failed. The old build is still the one that runs.
        case failed
    }

    /// The file `scripts/update.sh` writes, relative to the checkout.
    public static let stateFile = "build/update-state"
    /// The script's own log, relative to the checkout.
    public static let logFile = "build/update.log"

    public var stage: Stage
    /// Through the compile, 0 to 99; zero in every other stage.
    public var compilePercent: Int

    public init(stage: Stage, compilePercent: Int = 0) {
        self.stage = stage
        self.compilePercent = min(max(compilePercent, 0), 99)
    }

    /// The file's one line, or nil for anything else (an empty file, a half-written one).
    public static func parse(_ text: String) -> UpdateProgress? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return nil }
        switch first {
        case "pulling", "packages":
            return UpdateProgress(stage: .pulling)
        case "compiling":
            let percent = words.count > 1 ? Int(words[1]) ?? 0 : 0
            return UpdateProgress(stage: .compiling, compilePercent: percent)
        case "installing":
            return UpdateProgress(stage: .installing)
        case "done":
            return UpdateProgress(stage: .done)
        case "failed":
            return UpdateProgress(stage: .failed)
        default:
            return nil
        }
    }

    /// The whole update as one meter: pulling is the first tenth, the compile runs to 85 %, and
    /// installing fills the rest. The percentage a person reads, in the menu and the popover.
    public var overallPercent: Int {
        switch stage {
        case .pulling: return 5
        case .compiling: return 10 + compilePercent * 75 / 100
        case .installing: return 92
        case .done: return 100
        case .failed: return 0
        }
    }

    /// Which of the three steps the popover lights: 0 pulling, 1 compiling, 2 installing.
    public var stepIndex: Int {
        switch stage {
        case .pulling, .failed: return 0
        case .compiling: return 1
        case .installing, .done: return 2
        }
    }

    /// The three steps, in order, as the popover names them.
    public static var stepNames: [String] {
        [L10n.string("Pulling"), L10n.string("Compiling"), L10n.string("Installing")]
    }

    /// The stage in a word, lower case, for the middle of a sentence.
    var stageWord: String {
        switch stage {
        case .pulling, .failed: return L10n.string("pulling")
        case .compiling: return L10n.string("compiling")
        case .installing, .done: return L10n.string("installing")
        }
    }

    /// The menu's row while an update runs: `Updating · compiling 62%`. Text only: the menu is a
    /// native `NSMenu`, which has no room for a bar.
    public func menuLine(locale: Locale = .autoupdatingCurrent) -> String {
        L10n.format("Updating · %@ %@", stageWord, Format.percent(overallPercent, locale: locale))
    }

    /// The popover's line under the bar: `Compiling · 62% · capture carries on`.
    public func detailLine(locale: Locale = .autoupdatingCurrent) -> String {
        L10n.format(
            "%@ · %@ · capture carries on",
            UpdateProgress.stepNames[stepIndex], Format.percent(overallPercent, locale: locale)
        )
    }
}

/// Where the reader window was when an update quit the app, so the next launch reopens it there
/// (H5). `update.sh` ends the app with a SIGTERM, which runs no `applicationShouldTerminate`, so
/// the place is written into `app_state` while the update runs, not on the way out.
public struct UpdateResume: Equatable, Sendable {
    public static let key = "update_resume"

    /// The Settings section on screen, or nil for a reading page.
    public var settings: SettingsSection?
    public var place: ReaderPlace
    public var selection: ReaderSelection?

    public init(settings: SettingsSection? = nil, place: ReaderPlace = .today, selection: ReaderSelection? = nil) {
        self.settings = settings
        self.place = place
        self.selection = selection
    }

    /// `place=today;day=2026-12-16` or `place=weeks;week=2026-12-14;settings=general`.
    public var encoded: String {
        var parts = ["place=\(place.rawValue)"]
        switch selection {
        case let .day(day)?: parts.append("day=\(day)")
        case let .week(monday)?: parts.append("week=\(monday)")
        case nil: break
        }
        if let settings { parts.append("settings=\(settings.rawValue)") }
        return parts.joined(separator: ";")
    }

    public static func decode(_ text: String) -> UpdateResume? {
        var fields: [String: String] = [:]
        for part in text.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            fields[pair[0]] = pair[1]
        }
        guard let rawPlace = fields["place"], let place = ReaderPlace(rawValue: rawPlace) else { return nil }
        var selection: ReaderSelection?
        if let day = fields["day"] {
            selection = .day(day)
        } else if let monday = fields["week"] {
            selection = .week(monday)
        }
        return UpdateResume(
            settings: fields["settings"].flatMap(SettingsSection.init(rawValue:)),
            place: place, selection: selection
        )
    }
}

/// The few lines of `build/update.log` worth showing when an update did not build (H5).
///
/// The failure used to open the whole log in a text editor, compiler output and all. The sheet
/// that replaces it shows only the part `scripts/build-progress.sh` already picked out — the lines
/// under "The last errors:" — or, for a step that failed after the build, the end of the log.
public enum UpdateLog {
    public static func errorTail(_ log: String, maxLines: Int = 8) -> String {
        let lines = log.components(separatedBy: .newlines)
        if let start = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "The last errors:" }) {
            let block = lines[(start + 1)...]
                .prefix { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if !block.isEmpty { return block.suffix(maxLines).joined(separator: "\n") }
        }
        return lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.count <= 400 }
            .suffix(maxLines)
            .joined(separator: "\n")
    }
}

/// Why this copy cannot follow `main` by itself, as one cause and one thing to do (H5).
///
/// Settings used to say only that "this copy can't install it", and the reason went to the log.
public enum UpdateBlock: Equatable, Sendable {
    case otherBranch(String)
    case noBranch
    case localChanges
    case noUpstream
    case notSigned

    public enum Fix: Equatable, Sendable {
        /// Reveal the checkout in the Finder, where the branch or the changes are.
        case showFolder
        /// The troubleshooting section about the signing certificate.
        case howToFix
        /// Put this copy on `main`, then pull, rebuild and restart: in this folder when `main`
        /// is free to check out, or from the folder that already has it (`MainCheckout`).
        case switchToMain
    }

    /// The sentence Settings → General → Updates shows.
    public var line: String {
        switch self {
        case let .otherBranch(branch):
            return L10n.format("This copy is on the branch %@, so it skips updates.", branch)
        case .noBranch:
            return L10n.string("This copy isn't on a branch, so it skips updates.")
        case .localChanges:
            return L10n.string("This copy has local changes, so it skips updates.")
        case .noUpstream:
            return L10n.string("This copy's branch isn't linked to GitHub, so it skips updates.")
        case .notSigned:
            return L10n.string("This copy isn't signed with your certificate, so it skips updates.")
        }
    }

    public var fix: Fix {
        self == .notSigned ? .howToFix : .showFolder
    }

    /// A second button, for the one cause there is a whole answer to: a copy that is off `main`
    /// can be put back on it.
    public var secondFix: Fix? {
        switch self {
        case .otherBranch, .noBranch: return .switchToMain
        case .localChanges, .noUpstream, .notSigned: return nil
        }
    }

    /// The button beside the line.
    public var fixTitle: String { Self.title(fix) }

    public static func title(_ fix: Fix) -> String {
        switch fix {
        case .showFolder: return L10n.string("Show the folder")
        case .howToFix: return L10n.string("How to fix it…")
        case .switchToMain: return L10n.string("Switch to main…")
        }
    }

    /// What goes to the log: the same cause in the updater's own words.
    public var logReason: String {
        switch self {
        case let .otherBranch(branch): return "the checkout is on \(branch), not main"
        case .noBranch: return "the checkout has no branch checked out"
        case .localChanges: return "the checkout has uncommitted changes"
        case .noUpstream: return "the checkout's branch has no upstream"
        case .notSigned:
            return "no \"Worklens Dev\" certificate: run `make dev-cert` once; an update would reset Screen Recording"
        }
    }
}

/// Which folder has `main` checked out, from `git worktree list --porcelain`.
///
/// Git lets one branch be checked out in one worktree only, so a copy built from a worktree
/// cannot simply switch to `main` while the main checkout has it. **Switch to main…** then
/// rebuilds from that folder instead and takes over the installed app (`scripts/update.sh
/// --take-over`).
public enum MainCheckout {
    /// The worktree that has `branch` checked out, or nil when none has.
    public static func holder(of branch: String = "main", porcelain: String) -> String? {
        var worktree: String?
        for line in porcelain.components(separatedBy: .newlines) {
            if line.hasPrefix("worktree ") {
                worktree = String(line.dropFirst("worktree ".count))
            } else if line == "branch refs/heads/\(branch)" {
                return worktree
            } else if line.isEmpty {
                worktree = nil
            }
        }
        return nil
    }

    /// Whether `bundle` is an installed copy (in `/Applications` or `~/Applications`) rather than
    /// a checkout's `build/` bundle: only an installed copy is replaced when another folder takes
    /// over.
    public static func isInstalled(bundle: String, home: String = NSHomeDirectory()) -> Bool {
        let folder = (bundle as NSString).deletingLastPathComponent
        return folder == "/Applications" || folder == (home as NSString).appendingPathComponent("Applications")
    }
}
