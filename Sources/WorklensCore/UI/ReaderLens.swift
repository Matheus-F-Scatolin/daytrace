import Foundation

/// E8: the lens at the top of the reader's rail, which says whether Daytrace is capturing.
///
/// Capturing, the dot breathes; resting (idle, locked, asleep), it holds still; paused, the
/// ring turns grey, the dot gives way to two pause bars and a caption under the lens says until
/// when; stopped, or with no Screen Recording grant, the ring is grey and empty. Over budget is
/// still capturing: the screenshots are taken and kept, only their summaries wait.
public struct ReaderLens: Equatable, Sendable {
    public enum Mode: String, Equatable, Sendable {
        case capturing, resting, paused, off
    }

    public let mode: Mode
    /// The lines under the lens, top first: `Paused` / `until 15:02`. Empty while capturing.
    public let caption: [String]

    public init(mode: Mode, caption: [String] = []) {
        self.mode = mode
        self.caption = caption
    }

    /// The ring in the accent and a dot inside it.
    public var isLive: Bool { mode == .capturing || mode == .resting }

    public static func of(
        _ scheduler: SchedulerState, now: Date = Date(), timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> ReaderLens {
        switch scheduler {
        case .running, .budgetExceeded:
            return ReaderLens(mode: .capturing)
        case .idle, .locked, .asleep:
            return ReaderLens(mode: .resting)
        case .stopped:
            return ReaderLens(mode: .off, caption: [L10n.string("Stopped")])
        case .permissionMissing:
            return ReaderLens(mode: .off, caption: [L10n.string("Not capturing")])
        case let .paused(until):
            return ReaderLens(
                mode: .paused,
                caption: [L10n.string("Paused"), pausedUntil(until, now: now, timeZone: timeZone, locale: locale)]
            )
        }
    }

    /// What a click on the lens does, for its hover label: `Pause`, `Resume`, `Start`, and on a
    /// pause that ends by itself, when: `Resume  until 15:00`.
    public static func click(
        _ row: MenuModel.CaptureRow, _ scheduler: SchedulerState, timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> (title: String, until: String?) {
        switch row {
        case .pause: return (L10n.string("Pause"), nil)
        case .start: return (L10n.string("Start"), nil)
        case .resume:
            guard case let .paused(until?) = scheduler else { return (L10n.string("Resume"), nil) }
            let end = MenuModel.isMidnight(until, timeZone: timeZone)
                ? L10n.string("until tomorrow")
                : L10n.format("until %@", MenuModel.clock(until, timeZone: timeZone, locale: locale))
            return (L10n.string("Resume"), end)
        }
    }

    /// The second caption line: the same four answers the menu's status row gives, cut to fit
    /// under a 15 pt ring (docs/copy.md: a pause says what it is waiting for).
    static func pausedUntil(_ until: Date?, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        guard let until else { return L10n.string("until you resume") }
        if MenuModel.isMidnight(until, timeZone: timeZone) { return L10n.string("until tomorrow") }
        if let left = MenuModel.minutesLeft(until: until, now: now) {
            return L10n.plural(count: left, one: "%lld minute left", other: "%lld minutes left")
        }
        return L10n.format("until %@", MenuModel.clock(until, timeZone: timeZone, locale: locale))
    }
}
