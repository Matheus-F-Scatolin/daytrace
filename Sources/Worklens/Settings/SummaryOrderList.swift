import AppKit
import SwiftUI
import WorklensCore

/// Summaries' rows in the order Daytrace tries them (B1). With two or more listed, each listed row
/// carries a rank badge, and pressing and holding anywhere on it that is not one of its own
/// buttons lifts it a little off the page; dragging then slides its neighbours aside and the
/// badges renumber as it passes them. Letting go settles it on a small spring and writes the
/// order once, with one toast. Escape while it is held puts it back. Option-Command-Up or Down
/// moves a focused row one place.
///
/// The providers Daytrace does not try sit under a hairline, below "Not in the order", and never
/// drag. The arithmetic lives in `ReorderDrag`, the write in `AppModel.reorderSummaryProvider`.
struct SummaryOrderList<Row: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder let row: (SummaryProvider) -> Row

    @State private var session: Session?
    @State private var heights: [SummaryProvider: CGFloat] = [:]
    /// Rows with a field or a confirm open under them: a press there is typing, not a drag.
    @State private var holdsInput: Set<SummaryProvider> = []
    /// After Escape, the press that is still down does nothing more until it is released.
    @State private var ignoreUntilRelease = false
    @State private var escapeMonitor: Any?
    @State private var cursorPushed = false
    /// Under Reduce Motion the list dips and comes back instead of the row flying home.
    @State private var dimmed = false
    @GestureState private var pressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One press-and-drag, from the lift to the drop.
    private struct Session {
        let provider: SummaryProvider
        let geometry: ReorderDrag
        var translation: Double = 0
        var target: Int
        var lift: ConnectionRowLift = .raised
    }

    private static var space: String { "summaryOrder" }

    var body: some View {
        let listed = SummaryProviders.listed(model.config)
        let unlisted = SummaryProviders.defaultOrder.filter { !listed.contains($0) }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(listed.enumerated()), id: \.element) { index, provider in
                    listedRow(provider, index: index, listed: listed)
                }
            }
            .coordinateSpace(name: Self.space)
            .opacity(dimmed ? 0.35 : 1)
            if !unlisted.isEmpty {
                if !listed.isEmpty { notInTheOrder }
                ForEach(unlisted, id: \.self) { row($0) }
            }
        }
        .onPreferenceChange(SummaryRowHeights.self) { heights = $0 }
        .onPreferenceChange(SummaryRowHoldsInput.self) { holdsInput = $0 }
        .onChange(of: pressing) { _, now in
            guard !now else { return }
            // The press ended. onEnded has had its turn by the time this runs; a drag still in
            // the air here was cancelled by the system (the window lost focus), so it goes home.
            DispatchQueue.main.async {
                ignoreUntilRelease = false
                if session?.lift == .raised { cancel() }
            }
        }
        .onDisappear {
            removeEscapeMonitor()
            popCursor()
        }
    }

    // MARK: Rows

    private var notInTheOrder: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHairline()
            Text(String(localized: "Not in the order", comment: "Settings label"))
                .font(ReaderTheme.Size.chip)
                .foregroundStyle(ReaderTheme.faint)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private func listedRow(_ provider: SummaryProvider, index: Int, listed: [SummaryProvider]) -> some View {
        let multi = listed.count > 1
        let dragged = session?.provider == provider
        let raised = dragged && session?.lift == .raised
        row(provider)
            .environment(\.summaryRank, multi ? SummaryRank(
                number: rank(of: provider, listed: listed), of: listed.count,
                held: raised, quiet: !isConnected(provider)
            ) : nil)
            .environment(\.connectionRowLifted, dragged ? session?.lift : nil)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: SummaryRowHeights.self, value: [provider: proxy.size.height])
                }
            }
            .scaleEffect(raised && !reduceMotion ? 1.01 : 1)
            .offset(y: offset(of: provider, index: index))
            .zIndex(dragged ? 1 : 0)
            .gesture(
                holdThenDrag(provider, index: index, listed: listed),
                including: canDrag(provider, listed: listed) ? .all : .subviews
            )
            .focusable(multi, interactions: .activate)
            .onKeyPress(keys: [.upArrow, .downArrow], phases: .down) { press in
                keyMove(provider, press)
            }
    }

    private func canDrag(_ provider: SummaryProvider, listed: [SummaryProvider]) -> Bool {
        listed.count > 1 && !holdsInput.contains(provider) && (session == nil || session?.provider == provider)
    }

    private func isConnected(_ provider: SummaryProvider) -> Bool {
        SummaryConnection.make(
            provider, config: model.config, status: provider.tool.flatMap { model.subscriptionStatuses[$0] }
        ).isConnected
    }

    /// The place a row would take if the drag dropped now, counted from 1.
    private func rank(of provider: SummaryProvider, listed: [SummaryProvider]) -> Int {
        let resting = (listed.firstIndex(of: provider) ?? 0) + 1
        guard let session, session.geometry.heights.count == listed.count else { return resting }
        let order = session.geometry.order(target: session.target).map { listed[$0] }
        return (order.firstIndex(of: provider) ?? resting - 1) + 1
    }

    private func offset(of provider: SummaryProvider, index: Int) -> CGFloat {
        guard let session else { return 0 }
        if session.provider == provider { return CGFloat(session.geometry.clamped(session.translation)) }
        return CGFloat(session.geometry.shift(of: index, target: session.target))
    }

    // MARK: The drag

    /// Hold 0.2 s without wandering, then drag. A press on the row's own buttons, its ⋯ menu or
    /// its field stays theirs: a child's gesture wins over this one.
    private func holdThenDrag(_ provider: SummaryProvider, index: Int, listed: [SummaryProvider]) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .updating($pressing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard case let .second(true, drag) = value, !ignoreUntilRelease else { return }
                if session == nil { lift(provider, index: index, listed: listed) }
                if let drag { follow(drag.translation.height) }
            }
            .onEnded { value in
                guard case .second(true, _) = value, !ignoreUntilRelease else { return }
                drop()
            }
    }

    private func lift(_ provider: SummaryProvider, index: Int, listed: [SummaryProvider]) {
        let geometry = ReorderDrag(heights: listed.map { Double(heights[$0] ?? 0) }, from: index)
        tick()
        installEscapeMonitor()
        if !cursorPushed {
            NSCursor.closedHand.push()
            cursorPushed = true
        }
        withAnimation(Theme.Motion.animation(.press, reduceMotion: reduceMotion)) {
            session = Session(provider: provider, geometry: geometry, target: index)
        }
    }

    /// The row follows the pointer exactly; its neighbours glide only when the place it is over
    /// changes, with a tick you can feel on a Force Touch trackpad.
    private func follow(_ translation: CGFloat) {
        guard let current = session, current.lift == .raised else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { session?.translation = Double(translation) }
        let target = current.geometry.target(for: Double(translation))
        guard target != current.target else { return }
        tick()
        withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
            session?.target = target
        }
    }

    private func drop() {
        guard let current = session, current.lift == .raised else { return }
        removeEscapeMonitor()
        popCursor()
        let target = current.target
        if reduceMotion {
            commit(current.provider, to: target)
            dimmed = true
            withAnimation(Theme.Motion.crossfade) { dimmed = false }
            return
        }
        let rest = current.geometry.settleOffset(target: target)
        withAnimation(Theme.Motion.animation(.lift), completionCriteria: .logicallyComplete) {
            session?.translation = rest
            session?.lift = .settling
        } completion: {
            guard session?.provider == current.provider, session?.lift == .settling else { return }
            commit(current.provider, to: target)
        }
    }

    /// The row is already where the new order puts it, so the order changes under it with no
    /// motion at all; then the one write and its one toast.
    private func commit(_ provider: SummaryProvider, to target: Int) {
        session = nil
        model.reorderSummaryProvider(provider, to: target)
    }

    /// Escape, or a press the system took away: the row goes back to its place, nothing written.
    private func cancel() {
        guard let current = session, current.lift == .raised else { return }
        ignoreUntilRelease = pressing
        removeEscapeMonitor()
        popCursor()
        if reduceMotion {
            session = nil
            return
        }
        withAnimation(Theme.Motion.animation(.layout), completionCriteria: .logicallyComplete) {
            session?.translation = 0
            session?.target = current.geometry.from
            session?.lift = .settling
        } completion: {
            guard session?.provider == current.provider, session?.lift == .settling else { return }
            session = nil
        }
    }

    private func installEscapeMonitor() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { cancel() }
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }

    private func popCursor() {
        guard cursorPushed else { return }
        NSCursor.pop()
        cursorPushed = false
    }

    private func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: The keyboard

    private func keyMove(_ provider: SummaryProvider, _ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.contains(.option), press.modifiers.contains(.command), session == nil else {
            return .ignored
        }
        let before = SummaryProviders.listed(model.config)
        withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
            model.moveSummaryProvider(provider, by: press.key == .upArrow ? -1 : 1)
        }
        if SummaryProviders.listed(model.config) != before {
            tick()
            // Under Reduce Motion the rows trade places with no slide, so the list dips and comes
            // back, the same acknowledgement a drop gets.
            if reduceMotion {
                dimmed = true
                withAnimation(Theme.Motion.crossfade) { dimmed = false }
            }
        }
        return .handled
    }
}

// MARK: - The rank badge

/// A listed row's place in the order, while there are two or more (B1).
struct SummaryRank: Equatable {
    let number: Int
    let of: Int
    /// Lifted for a drag: the badge turns terracotta while it is in the air.
    let held: Bool
    /// Listed but not connected (signed out, not installed): its badge stays quieter.
    let quiet: Bool
}

private struct SummaryRankKey: EnvironmentKey {
    static let defaultValue: SummaryRank? = nil
}

extension EnvironmentValues {
    var summaryRank: SummaryRank? {
        get { self[SummaryRankKey.self] }
        set { self[SummaryRankKey.self] = newValue }
    }
}

/// The small round number in front of a provider's glyph. Nothing when the row is not ranked.
struct SummaryRankBadge: View {
    @Environment(\.summaryRank) private var rank
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let rank {
            Text(Format.count(rank.number))
                .font(ReaderTheme.Size.axis.weight(.semibold))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(rank.number)))
                .foregroundStyle(rank.held ? Color.white : (rank.quiet ? ReaderTheme.faint : ReaderTheme.muted))
                .frame(width: 18, height: 18)
                .background(Circle().fill(rank.held ? ReaderTheme.accent : ReaderTheme.active))
                .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: rank.held)
                .accessibilityLabel(L10n.format("%@ of %@", Format.count(rank.number), Format.count(rank.of)))
        }
    }
}

// MARK: - What the rows report up

/// Each listed row's height, measured where it lies, for `ReorderDrag`.
struct SummaryRowHeights: PreferenceKey {
    static let defaultValue: [SummaryProvider: CGFloat] = [:]
    static func reduce(value: inout [SummaryProvider: CGFloat], nextValue: () -> [SummaryProvider: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The rows with a field or an inline confirm open under them, which do not drag.
struct SummaryRowHoldsInput: PreferenceKey {
    static let defaultValue: Set<SummaryProvider> = []
    static func reduce(value: inout Set<SummaryProvider>, nextValue: () -> Set<SummaryProvider>) {
        value.formUnion(nextValue())
    }
}
