import Foundation
import WorklensCore

/// UX 25: the project on each row of the detail window, and moving one stretch to another.
extension AppModel {
    /// Off on the sample week, whose days are not yours to file.
    var canFileMoments: Bool { !isShowingSampleWeek && db != nil && taxonomy != nil }

    /// The day's project spans, read away from the main thread. Nil when there is nothing to show.
    func momentSpans(day: String) async -> [ProjectSpan]? {
        guard canFileMoments, let db, let taxonomy else { return nil }
        let intervals = DayAccounting.BaseIntervals(config: config)
        return await Task.detached(priority: .userInitiated) {
            (try? ProjectSpanService(db, taxonomy: taxonomy, baseIntervals: intervals).spans(day: day)) ?? nil
        }.value
    }

    /// The projects you are working on, under their groups, then `No project`.
    func momentProjectMenu() -> MomentProjectMenu? {
        guard canFileMoments, let taxonomy else { return nil }
        return MomentProjectMenu(ProjectsTree.build(
            taxonomy.current, today: DayBoundaries.dayString(Date()),
            settings: LifecycleSettings(config: config)
        ))
    }

    /// Files the moment's own stretch under `choice` as you, through the one writer of the
    /// catalog, so it is a line in What changed. The toast says the move and offers Undo.
    /// Returns whether it was filed.
    @discardableResult
    func moveMoment(
        _ moment: WaterfallDetail.Moment, to choice: MomentProjectMenu.Choice, outOf previous: String?
    ) -> Bool {
        guard canFileMoments, let editor = catalogEditor else { return false }
        do {
            let change = try editor.apply(.assign(from: moment.start, to: moment.end, project: choice.key), actor: .user)
            guard change.id != 0 else {
                detailToast(ProjectsCopy.nothingChanged)
                return false
            }
            todayDetailFiling += 1
            detailToast(MomentProjectCopy.moved(
                from: moment.start, to: moment.end, into: choice, outOf: previous,
                timeZone: .current, locale: .autoupdatingCurrent
            )) { [weak self] in self?.undoMove(change.id) ?? false }
            return true
        } catch {
            detailToast(sentence(for: error))
            return false
        }
    }

    private func undoMove(_ id: Int64) -> Bool {
        guard let editor = catalogEditor else { return false }
        defer { todayDetailFiling += 1 }
        do {
            try editor.undo(id, actor: .user)
            return true
        } catch {
            detailToast(sentence(for: error))
            return false
        }
    }

    private func detailToast(_ text: String, undo: (@MainActor () -> Bool)? = nil) {
        todayDetailToast = SettingsToast(id: (todayDetailToast?.id ?? 0) + 1, text: text, undo: undo)
    }

    private func sentence(for error: Error) -> String {
        let names = (taxonomy?.current.projectList ?? []).map { ($0.key, $0.name) }
        return ProjectsCopy.sentence(for: error, names: Dictionary(names, uniquingKeysWith: { first, _ in first }))
    }
}
