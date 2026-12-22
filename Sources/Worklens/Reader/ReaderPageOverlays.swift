import AppKit
import SwiftUI
import WorklensCore

/// Where the page's title is, for the month that opens under it.
private struct ReaderTitleAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension View {
    /// UX 18: a click on the page's title opens the month under it.
    func readerCalendarTitle(_ model: AppModel) -> some View {
        modifier(ReaderCalendarTitle(model: model))
    }

    /// The hand while `active`, for a view whose clickable parts it only knows by hit-testing.
    func pointingHand(_ active: Bool) -> some View { modifier(PointingHandWhile(active: active)) }
}

private struct ReaderCalendarTitle: ViewModifier {
    @ObservedObject var model: AppModel
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let lit = hovered || model.readerOverlay == .calendar
        Button { model.toggleReaderOverlay(.calendar) } label: {
            content
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem)
                        .fill(ReaderTheme.rail)
                        .padding(.horizontal, -8)
                        .padding(.vertical, -1)
                        .opacity(lit ? 1 : 0)
                        .animation(Theme.Motion.wash(entering: lit, reduceMotion: reduceMotion), value: lit)
                )
                .contentShape(Rectangle().inset(by: -1))
        }
        .buttonStyle(StillButtonStyle())
        .onHover { hovered = $0 }
        .modifier(PointingHandCursor())
        .anchorPreference(key: ReaderTitleAnchor.self, value: .bounds) { $0 }
        .accessibilityHint(ReaderMonthCopy.titleHint)
    }
}

/// A button that looks exactly like its label, pressed or not.
struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct PointingHandWhile: ViewModifier {
    let active: Bool
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onChange(of: active) { _, active in set(active) }
            .onDisappear { set(false) }
    }

    private func set(_ on: Bool) {
        guard on != pushed else { return }
        if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        pushed = on
    }
}

/// Everything that sits over a reading page: the month under its title, the ⌘F field with the
/// page dimmed behind it, and the two-finger swipe that turns it (UX 18, 19, 29).
struct ReaderPageOverlays: ViewModifier {
    @ObservedObject var model: AppModel
    /// The window's own step, so a swipe turns the page and nudges at the ends as ← → do.
    let step: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let calendarWidth: CGFloat = 260
    private static let findWidth: CGFloat = 480

    func body(content: Content) -> some View {
        let finding = model.readerOverlay == .find
        content
            .environment(\.readerOverlayOpen, model.readerOverlay != nil)
            .opacity(finding ? 0.6 : 1)
            .animation(Theme.Motion.crossfade, value: finding)
            .accessibilityHidden(finding)
            .background(ReaderSwipe(
                isActive: model.readerOverlay == nil && model.tour.state == nil && model.readerHasDays,
                step: step
            ))
            .overlayPreferenceValue(ReaderTitleAnchor.self) { anchor in
                GeometryReader { page in
                    if let anchor { calendar(under: page[anchor], page: page.size.width) }
                }
            }
            .overlay(alignment: .top) {
                if finding {
                    FindField(model: model)
                        .frame(maxWidth: Self.findWidth)
                        .padding(.horizontal, 16)
                        .padding(.top, 64)
                        .transition(appearing(.opacity.combined(with: .offset(y: -8))))
                }
            }
    }

    private func calendar(under title: CGRect, page: CGFloat) -> some View {
        let weeks = model.readerPlace == .weeks
        let wanted = weeks ? title.minX - 6 : title.midX - Self.calendarWidth / 2
        let x = max(8, min(wanted, page - Self.calendarWidth - 8))
        let y = title.maxY + 8
        // Placed outside the card's transition, so it unfolds from its own top edge instead of
        // sliding in from the page's corner.
        return ZStack {
            if model.readerOverlay == .calendar {
                ReaderCalendarCard(
                    model: model, mode: weeks ? .week : .day,
                    title: title.insetBy(dx: -1, dy: -1).offsetBy(dx: -x, dy: -y)
                )
                .transition(appearing(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))))
            }
        }
        .frame(width: Self.calendarWidth)
        .offset(x: x, y: y)
    }

    private func appearing(_ arrive: AnyTransition) -> AnyTransition {
        .asymmetric(
            insertion: Theme.Motion.transition(arrive, reduceMotion: reduceMotion)
                .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)),
            removal: .opacity.animation(.easeOut(duration: ReaderMotion.pageOut))
        )
    }
}

/// The keys and clicks of a card open over the page: every key first goes to `key`, and a click
/// outside the card calls `outside` and still does what it was for. A local monitor, because a
/// text field and the window's own shortcuts would otherwise take the arrows, Return and Esc.
struct OverlayKeys: NSViewRepresentable {
    enum Key: Equatable {
        case left, right, up, down, open, close
    }

    /// Clicks here are not outside: the title the card hangs from, which closes it itself. In the
    /// card's own space.
    var keeping: CGRect = .null
    /// Whether a letter typed while nothing has the caret goes to the card's text field, which
    /// takes the caret first.
    var typesIntoField = false
    /// Returns whether the key was used.
    let key: (Key) -> Bool
    let outside: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.owner = self
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) { view.owner = self }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.owner = nil }

    final class MonitorView: NSView {
        private var monitor: Any?
        override var isFlipped: Bool { true }

        var owner: OverlayKeys? {
            didSet {
                if owner != nil, monitor == nil {
                    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                        self?.handle(event) ?? event
                    }
                } else if owner == nil, let monitor {
                    NSEvent.removeMonitor(monitor)
                    self.monitor = nil
                }
            }
        }

        /// The event to pass on, or nil inside the optional when it was used.
        private func handle(_ event: NSEvent) -> NSEvent?? {
            guard let owner, let window, event.window === window, window.attachedSheet == nil else {
                return .some(event)
            }
            if event.type == .leftMouseDown {
                let point = convert(event.locationInWindow, from: nil)
                if !bounds.contains(point), !owner.keeping.contains(point) { owner.outside() }
                return .some(event)
            }
            // Mid-word in an input method, the arrows and Return are the input method's.
            if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return .some(event) }
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard held.isEmpty, let key = Self.key(event.keyCode) else {
                if owner.typesIntoField, held.isSubset(of: [.shift, .option]), Self.types(event) { takeCaret(in: window) }
                return .some(event)
            }
            // One press, one layer: a held Return or Esc does not go on to the next thing.
            if key == .open || key == .close, event.isARepeat { return .some(nil) }
            return .some(owner.key(key) ? nil : event)
        }

        /// Not Tab, Delete or a function key.
        private static func types(_ event: NSEvent) -> Bool {
            guard let first = event.characters?.unicodeScalars.first else { return true }
            return first.value >= 0x20 && first.value != 0x7F && !(0xF700...0xF8FF).contains(first.value)
        }

        private func takeCaret(in window: NSWindow) {
            guard !(window.firstResponder is NSText), let page = window.contentView else { return }
            var views = [page]
            while let view = views.popLast() {
                if let field = view as? NSTextField, field.isEditable, !field.isHiddenOrHasHiddenAncestor,
                   bounds.intersects(convert(field.bounds, from: field)) {
                    window.makeFirstResponder(field)
                    // Taking the caret selects what is there; typing goes on after it.
                    field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
                    return
                }
                views.append(contentsOf: view.subviews)
            }
        }

        private static func key(_ code: UInt16) -> Key? {
            switch code {
            case 123: return .left
            case 124: return .right
            case 125: return .down
            case 126: return .up
            case 36, 76: return .open
            case 53: return .close
            default: return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// UX 29: watches the trackpad over the page and calls `step` once when two fingers go sideways.
/// It only listens: every event goes on, so scrolling is what it always was.
private struct ReaderSwipe: NSViewRepresentable {
    let isActive: Bool
    let step: (Int) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.step = isActive ? step : nil
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) { view.step = isActive ? step : nil }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.step = nil }

    final class MonitorView: NSView {
        private var monitor: Any?
        private var swipe = SwipeTurn()

        var step: ((Int) -> Void)? {
            didSet {
                if step != nil, monitor == nil {
                    swipe = SwipeTurn()
                    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                        self?.watch(event)
                        return event
                    }
                } else if step == nil, let monitor {
                    NSEvent.removeMonitor(monitor)
                    self.monitor = nil
                }
            }
        }

        private func watch(_ event: NSEvent) {
            guard let window, event.window === window, window.attachedSheet == nil,
                  event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
                  bounds.contains(convert(event.locationInWindow, from: nil)),
                  let phase = Self.phase(event.phase)
            else { return }
            // Natural scrolling reports the way the fingers went; without it, the way the page did.
            let sign: Double = event.isDirectionInvertedFromDevice ? 1 : -1
            let turn = swipe.feed(
                dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY * sign, phase: phase)
            if let turn { step?(turn) }
        }

        private static func phase(_ phase: NSEvent.Phase) -> SwipeTurn.Phase? {
            if phase.contains(.began) { return .began }
            if phase.contains(.changed) { return .changed }
            if phase.contains(.ended) || phase.contains(.cancelled) { return .ended }
            return nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
