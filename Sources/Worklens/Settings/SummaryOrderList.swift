import AppKit
import SwiftUI
import WorklensCore

/// Summaries' rows, only the ways in the order, top to bottom as Daytrace tries them (A1). With two
/// or more, each row has a grip, the one in use carries a small "In use" tag, and the others say
/// when they step in ("If Claude can't answer"). Pressing anywhere on a row that is not one of its
/// own buttons and either holding or simply dragging lifts it a little off the page, on the first
/// press, in a window that is not yet in front too; dragging slides its neighbours aside, and the
/// tag and the lines follow the order as it changes. Letting go settles it on a small spring, and
/// the new order is drawn at once and held until the saved one catches up (`SummaryOrderDraft`),
/// so the row never jumps back while the file reloads. Escape while it is held puts it back.
/// Up and Down on a focused grip move its row one place; VoiceOver has Move up and Move down.
///
/// The ways not in the order are behind "Connect ChatGPT or Gemini", in `SummaryConnectPanel`.
/// The arithmetic lives in `ReorderDrag` and `SummaryOrder`, the write in
/// `AppModel.saveSummaryOrder`.
struct SummaryOrderList<Row: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder let row: (SummaryProvider) -> Row

    @State private var draft = SummaryOrderDraft()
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
    /// A row that just joined the order (Connect, or Undo on a Disconnect), washed for a moment.
    @State private var fresh: SummaryProvider?
    @State private var freshReset: Task<Void, Never>?
    @GestureState private var pressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One press-and-drag, from the lift to the drop.
    private struct Session {
        let provider: SummaryProvider
        /// The order as it was drawn when the row was lifted; `geometry` counts in it.
        let order: [SummaryProvider]
        let geometry: ReorderDrag
        var translation: Double = 0
        var target: Int
        var lift: ConnectionRowLift = .raised

        /// The order if the row dropped now.
        var preview: [SummaryProvider] { geometry.order(target: target).map { order[$0] } }
    }

    private static var space: String { "summaryOrder" }

    /// The saved order, as the file has it.
    private var saved: [SummaryProvider] { SummaryOrder.rows(model.config) }

    var body: some View {
        let saved = saved
        let listed = draft.shown(saved: saved)
        let preview = preview(listed)
        let inUse = SummaryOrder.inUse(preview, isConnected: isConnected)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(listed.enumerated()), id: \.element) { index, provider in
                listedRow(provider, index: index, listed: listed, preview: preview, inUse: inUse)
            }
        }
        .coordinateSpace(name: Self.space)
        .opacity(dimmed ? 0.35 : 1)
        .onPreferenceChange(SummaryRowHeights.self) { heights = $0 }
        .onPreferenceChange(SummaryRowHoldsInput.self) { holdsInput = $0 }
        .onChange(of: saved) { old, new in
            draft.settle(saved: new)
            if let joined = new.last(where: { !old.contains($0) }) { flash(joined) }
        }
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
            freshReset?.cancel()
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func listedRow(
        _ provider: SummaryProvider, index: Int, listed: [SummaryProvider],
        preview: [SummaryProvider], inUse: SummaryProvider?
    ) -> some View {
        let dragged = session?.provider == provider
        let raised = dragged && session?.lift == .raised
        row(provider)
            .environment(\.summaryOrderPlace, SummaryOrderPlace(
                order: preview, inUse: inUse == provider, held: raised
            ))
            .environment(\.summaryOrderMove, SummaryOrderMove { moving, offset in
                keyMove(moving, by: offset)
            })
            .environment(\.connectionRowLifted, dragged ? session?.lift : nil)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: SummaryRowHeights.self, value: [provider: proxy.size.height])
                }
            }
            .background {
                // A way that just joined the order is washed in the accent for a moment.
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field, style: .continuous)
                    .fill(ReaderTheme.accentSoft)
                    .padding(.horizontal, -8)
                    .opacity(fresh == provider ? 1 : 0)
                    .animation(Theme.Motion.wash(entering: fresh == provider, reduceMotion: reduceMotion), value: fresh)
                    .accessibilityHidden(true)
            }
            // The whole row takes the press, not only its text and icons: the hover wash under it
            // is transparent until the pointer has been over the row, and a transparent view is
            // not hit, so a press in a gap between the words used to land on nothing.
            .contentShape(Rectangle())
            .scaleEffect(raised && !reduceMotion ? 1.01 : 1)
            .offset(y: offset(of: provider, index: index))
            .zIndex(dragged ? 1 : 0)
            .gesture(
                pressThenDrag(provider, index: index, listed: listed),
                including: canDrag(provider, listed: listed) ? .all : .subviews
            )
            .dragsOnFirstClick()
    }

    private func canDrag(_ provider: SummaryProvider, listed: [SummaryProvider]) -> Bool {
        listed.count > 1 && !holdsInput.contains(provider) && (session == nil || session?.provider == provider)
    }

    private func isConnected(_ provider: SummaryProvider) -> Bool {
        SummaryConnection.make(
            provider, config: model.config, status: provider.tool.flatMap { model.subscriptionStatuses[$0] }
        ).isConnected
    }

    /// The order the rows' tag and lines read from: where a drag would drop now, else as drawn.
    private func preview(_ listed: [SummaryProvider]) -> [SummaryProvider] {
        guard let session, session.order == listed else { return listed }
        return session.preview
    }

    private func offset(of provider: SummaryProvider, index: Int) -> CGFloat {
        guard let session else { return 0 }
        if session.provider == provider { return CGFloat(session.geometry.clamped(session.translation)) }
        return CGFloat(session.geometry.shift(of: index, target: session.target))
    }

    private func flash(_ provider: SummaryProvider) {
        fresh = provider
        freshReset?.cancel()
        freshReset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            fresh = nil
        }
    }

    // MARK: The drag

    private typealias PressValue = ExclusiveGesture<
        SequenceGesture<LongPressGesture, DragGesture>, DragGesture
    >.Value

    /// Either hold 0.2 s without wandering, which lifts the row where it is, or just drag: a
    /// press that moves before the hold is up used to fail the hold and do nothing at all, so the
    /// row only moved for a second, slower try. A press on the row's own buttons or its field
    /// stays theirs: a child's gesture wins over this one.
    private func pressThenDrag(_ provider: SummaryProvider, index: Int, listed: [SummaryProvider]) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .exclusively(before: DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space)))
            .updating($pressing) { value, state, _ in
                if Self.lifted(value) != nil { state = true }
            }
            .onChanged { value in
                guard let lifted = Self.lifted(value), !ignoreUntilRelease else { return }
                if session == nil { lift(provider, index: index, listed: listed) }
                if let drag = lifted.drag { follow(drag.translation.height) }
            }
            .onEnded { value in
                guard Self.lifted(value) != nil, !ignoreUntilRelease else { return }
                drop()
            }
    }

    /// A press that has lifted its row, by the hold or by moving.
    private struct Lifted {
        /// The drag so far; nil between the hold and the first movement.
        let drag: DragGesture.Value?
    }

    private static func lifted(_ value: PressValue) -> Lifted? {
        switch value {
        case let .first(.second(true, drag)): return Lifted(drag: drag)
        case let .second(drag): return Lifted(drag: drag)
        default: return nil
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
            session = Session(provider: provider, order: listed, geometry: geometry, target: index)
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
        let order = current.preview
        if reduceMotion {
            commit(order)
            dimmed = true
            withAnimation(Theme.Motion.crossfade) { dimmed = false }
            return
        }
        let rest = current.geometry.settleOffset(target: current.target)
        withAnimation(Theme.Motion.animation(.lift), completionCriteria: .logicallyComplete) {
            session?.translation = rest
            session?.lift = .settling
        } completion: {
            guard session?.provider == current.provider, session?.lift == .settling else { return }
            commit(order)
        }
    }

    /// The row is already where the new order puts it, so the order changes under it with no
    /// motion at all and is held there (`SummaryOrderDraft`) while it is written; a refused write
    /// slides the rows back to the saved order.
    private func commit(_ order: [SummaryProvider]) {
        let saved = saved
        var still = Transaction()
        still.disablesAnimations = true
        var picked = false
        withTransaction(still) {
            session = nil
            picked = draft.pick(order, saved: saved)
        }
        guard picked else { return }
        if !model.saveSummaryOrder(order) {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                draft.refused()
            }
        }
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

    // MARK: The keyboard and VoiceOver

    /// Up or Down on a grip, or VoiceOver's Move up and Move down: one place, drawn at once and
    /// written once. VoiceOver hears where the row is now.
    private func keyMove(_ provider: SummaryProvider, by offset: Int) {
        guard session == nil else { return }
        let saved = saved
        let current = draft.shown(saved: saved)
        let next = SummaryOrder.moving(provider, by: offset, in: current)
        guard next != current else { return }
        tick()
        withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
            _ = draft.pick(next, saved: saved)
        }
        if !model.saveSummaryOrder(next) {
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                draft.refused()
            }
            return
        }
        let inUse = SummaryOrder.inUse(next, isConnected: isConnected) == provider
        model.settingsAnnounce(SummaryOrder.handleLabel(provider, in: next, inUse: inUse))
        // Under Reduce Motion the rows trade places with no slide, so the list dips and comes
        // back, the same acknowledgement a drop gets.
        if reduceMotion {
            dimmed = true
            withAnimation(Theme.Motion.crossfade) { dimmed = false }
        }
    }
}

// MARK: - What a row is told

/// A row's place in the order as it reads right now, the drag's preview included (A1).
struct SummaryOrderPlace: Equatable {
    /// The order the row's line names its predecessors from.
    let order: [SummaryProvider]
    /// The row Daytrace summarizes with: it carries the "In use" tag.
    let inUse: Bool
    /// Lifted for a drag.
    let held: Bool

    /// Two or more: the rows have grips and can be dragged.
    var movable: Bool { order.count > 1 }
}

/// Moves a row one place, for its grip's arrow keys and VoiceOver's actions.
struct SummaryOrderMove {
    let perform: (SummaryProvider, Int) -> Void

    func callAsFunction(_ provider: SummaryProvider, by offset: Int) { perform(provider, offset) }
}

private struct SummaryOrderPlaceKey: EnvironmentKey {
    static let defaultValue: SummaryOrderPlace? = nil
}

private struct SummaryOrderMoveKey: EnvironmentKey {
    static let defaultValue: SummaryOrderMove? = nil
}

extension EnvironmentValues {
    var summaryOrderPlace: SummaryOrderPlace? {
        get { self[SummaryOrderPlaceKey.self] }
        set { self[SummaryOrderPlaceKey.self] = newValue }
    }

    var summaryOrderMove: SummaryOrderMove? {
        get { self[SummaryOrderMoveKey.self] }
        set { self[SummaryOrderMoveKey.self] = newValue }
    }
}

// MARK: - The grip

/// Six dots, two by three, in front of a row's glyph while there are two or more (A1). It lights
/// with the row under the pointer; focused, Up and Down move the row, and VoiceOver reads the
/// row's place and offers Move up and Move down.
struct SummaryOrderGrip: View {
    let provider: SummaryProvider
    /// The pointer is over the row this grip belongs to.
    let rowHovered: Bool
    @Environment(\.summaryOrderPlace) private var place
    @Environment(\.summaryOrderMove) private var move
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    var body: some View {
        if let place, place.movable {
            let lit = rowHovered || focused || place.held
            GripDots()
                .foregroundStyle(lit ? ReaderTheme.text : ReaderTheme.faint)
                .frame(width: 22, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip, style: .continuous)
                        .fill(ReaderTheme.active)
                        .opacity(lit ? 1 : 0)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip, style: .continuous)
                        .strokeBorder(ReaderTheme.accent, lineWidth: 1.5)
                        .opacity(focused ? 1 : 0)
                )
                .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: lit)
                .contentShape(Rectangle())
                .focusable(true, interactions: .activate)
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(keys: [.upArrow, .downArrow], phases: .down) { press in
                    guard press.modifiers.isEmpty || press.modifiers == [.option, .command] else { return .ignored }
                    move?(provider, by: press.key == .upArrow ? -1 : 1)
                    return .handled
                }
                .grabCursor()
                .help(String(localized: "Drag to change the order, or use the arrow keys", comment: "Tooltip"))
                .accessibilityElement()
                .accessibilityLabel(SummaryOrder.handleLabel(provider, in: place.order, inUse: place.inUse))
                .accessibilityHint(String(localized: "Arrow keys move it.", comment: "VoiceOver hint"))
                .summaryOrderActions(provider, place: place, move: move)
        }
    }
}

/// The dots themselves, in the current foreground style.
private struct GripDots: View {
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2) {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// VoiceOver's Move up and Move down on a row in an order of two or more, where they apply.
    @ViewBuilder
    func summaryOrderActions(_ provider: SummaryProvider, place: SummaryOrderPlace?, move: SummaryOrderMove?) -> some View {
        if let place, let move, place.movable, let index = place.order.firstIndex(of: provider) {
            self
                .accessibilityActions {
                    if index > 0 {
                        Button(String(localized: "Move up", comment: "VoiceOver action")) { move(provider, by: -1) }
                    }
                    if index < place.order.count - 1 {
                        Button(String(localized: "Move down", comment: "VoiceOver action")) { move(provider, by: 1) }
                    }
                }
        } else {
            self
        }
    }

    /// The open hand over a grip (macOS 15 and later).
    @ViewBuilder
    fileprivate func grabCursor() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.grabIdle)
        } else {
            self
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

extension View {
    /// A press in a window that is not in front both brings it forward and starts the drag,
    /// rather than only bringing it forward (macOS 15 and later; on 14 the first click still only
    /// activates the window).
    @ViewBuilder
    fileprivate func dragsOnFirstClick() -> some View {
        if #available(macOS 15.0, *) {
            allowsWindowActivationEvents(true)
        } else {
            self
        }
    }
}
