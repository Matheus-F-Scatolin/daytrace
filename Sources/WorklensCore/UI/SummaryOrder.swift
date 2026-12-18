import Foundation

/// Settings → Connections' Summaries list (A1): only the ways of summarizing that are in the order,
/// top to bottom as Daytrace tries them. The one Daytrace summarizes with carries an "In use" tag;
/// the others say when they step in, by the names above them, so a drag that changes the order
/// changes those lines as it goes. The rest are offered behind "Connect ChatGPT or Gemini".
///
/// Everything here is words and list arithmetic; the drag, the focus and the panel are the view's.
public enum SummaryOrder {
    /// The rows, in order: what `SUMMARY_PROVIDERS` lists, Gemini only while a key is saved. A
    /// listed one that stopped working stays, and says so; it is still in the order.
    public static func rows(_ config: Config) -> [SummaryProvider] {
        let hasGeminiKey = !(config.geminiAPIKey ?? "").isEmpty
        return SummaryProviders.listed(config).filter { $0 != .gemini || hasGeminiKey }
    }

    /// The ways not in the order yet, in the order the connect panel offers them.
    public static func unconnected(_ rows: [SummaryProvider]) -> [SummaryProvider] {
        SummaryProviders.defaultOrder.filter { !rows.contains($0) }
    }

    /// What `SUMMARY_PROVIDERS` is written as for the order shown: the rows, then anything the
    /// file lists that the list does not draw (Gemini without a key), so a reorder drops nothing.
    public static func saving(_ shown: [SummaryProvider], config: Config) -> [SummaryProvider] {
        shown + SummaryProviders.listed(config).filter { !shown.contains($0) }
    }

    /// `SUMMARY_PROVIDERS` after Connect in the panel: the new way at the end of the order, so the
    /// order the person chose stands, whatever it is. (The welcome window's `connecting` keeps a
    /// list in the default order in the default order instead.)
    public static func joining(_ provider: SummaryProvider, config: Config) -> [SummaryProvider] {
        let current = SummaryProviders.listed(config)
        guard !current.contains(provider) else { return current }
        return current + [provider]
    }

    /// The order after the arrow keys or VoiceOver moved `provider` one place earlier (`by: -1`)
    /// or later (`by: 1`). Unchanged at either end, or for a provider not in the order.
    public static func moving(_ provider: SummaryProvider, by offset: Int, in order: [SummaryProvider]) -> [SummaryProvider] {
        var list = order
        guard let here = list.firstIndex(of: provider) else { return list }
        let there = here + offset
        guard list.indices.contains(there) else { return list }
        list.remove(at: here)
        list.insert(provider, at: there)
        return list
    }

    /// The row that carries "In use": the first in the order that is connected. Nil when none is,
    /// as when the only one listed has been signed out.
    public static func inUse(
        _ order: [SummaryProvider], isConnected: (SummaryProvider) -> Bool
    ) -> SummaryProvider? {
        order.first(where: isConnected)
    }

    // MARK: - Words

    /// A row's second line below the first place: `If Claude can't answer`, `If Claude and
    /// ChatGPT can't answer`. Nil for the first row, whose line says what it summarizes with.
    public static func fallbackLine(_ provider: SummaryProvider, in order: [SummaryProvider]) -> String? {
        guard let index = order.firstIndex(of: provider), index > 0 else { return nil }
        let above = order.prefix(index).map(SummaryConnection.name)
        switch above.count {
        case 1:
            return L10n.format("If %@ can't answer", above[0])
        default:
            let head = above.dropLast().joined(separator: ", ")
            return L10n.format("If %@ and %@ can't answer", head, above[above.count - 1])
        }
    }

    /// The sentence under "Summaries": how the order works with two or more, what one alone
    /// means, and what the group is for with none.
    public static func note(_ order: [SummaryProvider]) -> String {
        switch order.count {
        case 0:
            return L10n.string("How each screenshot gets its one-line summary.")
        case 1:
            return L10n.format(
                "Only %@ summarizes your screenshots. If it can't answer, they wait until it can.",
                SummaryConnection.name(order[0]))
        default:
            return L10n.string("Daytrace uses the top one. Drag a row to change the order.")
        }
    }

    /// The small button under the list: `Connect ChatGPT or Gemini`, naming only what is not in
    /// the order yet. Nil when everything is, and with nothing in the order, where the plain
    /// "Connect a way to summarize" stands in its place.
    public static func connectMoreLabel(rows: [SummaryProvider]) -> String? {
        let missing = unconnected(rows)
        guard !rows.isEmpty, !missing.isEmpty else { return nil }
        let names = missing.map(SummaryConnection.name)
        switch names.count {
        case 1:
            return L10n.format("Connect %@", names[0])
        default:
            return L10n.format("Connect %@ or %@", names.dropLast().joined(separator: ", "), names[names.count - 1])
        }
    }

    /// The connect panel's heading: another way beside the ones in the order, or the first.
    public static func panelTitle(rows: [SummaryProvider]) -> String {
        rows.isEmpty
            ? L10n.string("Connect a way to summarize")
            : L10n.string("Connect another way to summarize")
    }

    /// The line under the panel's heading.
    public static func panelNote(rows: [SummaryProvider]) -> String {
        rows.isEmpty
            ? L10n.string("Any one way is enough. Each screenshot goes to one service only.")
            : L10n.string("It joins the end of your order. Each screenshot still goes to one service only: the first that answers.")
    }

    /// What VoiceOver reads on a row's handle: `Claude, in use, 1 of 3` or `Gemini, 3 of 3`.
    public static func handleLabel(
        _ provider: SummaryProvider, in order: [SummaryProvider], inUse: Bool
    ) -> String {
        let name = SummaryConnection.name(provider)
        let place = (order.firstIndex(of: provider) ?? 0) + 1
        let position = L10n.format("%@ of %@", Format.count(place), Format.count(order.count))
        return inUse
            ? L10n.format("%@, in use, %@", name, position)
            : L10n.format("%@, %@", name, position)
    }
}

/// The order a drag or an arrow key just picked, shown at once and held until the saved order
/// catches up (A1). Without it a dropped row jumped back to its old place for as long as the save
/// took to reload, then forward again. A refused save puts the saved order back.
///
/// A `PendingChoice` over the list, with one rule of its own: a pick is only good for the same
/// rows. When a connect or a disconnect changes which ones are in the order, the saved order is
/// drawn as it is, so a held reorder can never hide a row coming or going.
public struct SummaryOrderDraft: Equatable {
    private var choice = PendingChoice<[SummaryProvider]>()

    public init() {}

    /// The order to draw.
    public func shown(saved: [SummaryProvider]) -> [SummaryProvider] {
        let picked = choice.shown(saved: saved)
        return Set(picked) == Set(saved) && picked.count == saved.count ? picked : saved
    }

    /// Whether an order is on its way to the file.
    public var isPending: Bool { choice.pending != nil }

    /// Records a new order. False when it is what is already shown, so there is nothing to save.
    public mutating func pick(_ order: [SummaryProvider], saved: [SummaryProvider]) -> Bool {
        if shown(saved: saved) != choice.shown(saved: saved) { choice = PendingChoice() }
        return choice.pick(order, saved: saved)
    }

    /// The save was refused: back to what was shown before.
    public mutating func refused() {
        choice.refused()
    }

    /// The saved order changed: a pick it now matches has landed; one whose rows it no longer
    /// has is dropped.
    public mutating func settle(saved: [SummaryProvider]) {
        if let pending = choice.pending, Set(pending) != Set(saved) || pending.count != saved.count {
            choice = PendingChoice()
            return
        }
        choice.settle(saved: saved)
    }
}
