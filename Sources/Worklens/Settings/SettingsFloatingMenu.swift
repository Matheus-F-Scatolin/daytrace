import AppKit
import SwiftUI
import WorklensCore

// MARK: - The floating menu (C2a)

/// The frosted menu a `SettingsMenu` value box opens (C2a): a translucent panel beside the box,
/// a highlight that glides under the pointer or the arrow keys, quiet words on the trailing side
/// of a row, and a terracotta check that draws itself in on the choice in force.
///
/// It is a borderless child window rather than a SwiftUI overlay, so a Settings card or the
/// scroll view never clips it, and it never becomes key: the Settings window keeps its focus and
/// its title bar while the menu is up, the way a real menu leaves them. So the keys reach it
/// through a local monitor, and the pointer through its own tracking area (`RootView`), which
/// works whether or not the window is key. A click anywhere outside it, Escape, Tab, scrolling,
/// or the window or the app losing focus closes it.
///
/// One is open at a time (`current`). `SettingsPage`'s Escape-closes-Settings monitor leaves
/// Escape alone while one is open.
@MainActor
final class SettingsFloatingMenu {
    struct Row {
        let title: String
        /// Quiet words on the trailing side: `240 an hour` beside `15 seconds`.
        let aside: String?
        /// A quiet heading over this row: the group its projects are in (UX 25).
        var heading: String?
        /// Set apart from the rows above by a hairline.
        var divided = false
    }

    /// The menu on screen, if any.
    private(set) static var current: SettingsFloatingMenu?
    static var isOpen: Bool { current != nil }

    private let model: SettingsFloatingMenuModel
    private let panel = Panel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private weak var parent: NSWindow?
    private let onPick: (Int) -> Void
    private let onClose: () -> Void
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var finished = false
    private var picking = false
    /// Where the pointer was as the menu opened: the row under it is not highlighted until it moves.
    private var pointer = RestingPointer(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y)

    /// Opens the menu from `anchor`, the value box, closing any other one first. `chosen` is the
    /// row of the choice in force; `byKeyboard` shows the highlight on it at once. `onPick` gets
    /// the row picked; `onClose` runs once, however the menu closes.
    @discardableResult
    static func open(
        from anchor: NSView, label: String, rows: [Row], samples: [String?], chosen: Int?, byKeyboard: Bool,
        onPick: @escaping (Int) -> Void, onClose: @escaping () -> Void
    ) -> SettingsFloatingMenu? {
        guard let window = anchor.window, !rows.isEmpty else { return nil }
        current?.close(animated: false)
        let model = SettingsFloatingMenuModel(
            label: label, rows: rows, samples: samples, chosen: chosen, byKeyboard: byKeyboard,
            minWidth: max(anchor.bounds.width, MenuList.minimumWidth))
        let menu = SettingsFloatingMenu(model: model, parent: window, onPick: onPick, onClose: onClose)
        current = menu
        menu.show(from: window.convertToScreen(anchor.convert(anchor.bounds, to: nil)))
        return menu
    }

    private init(
        model: SettingsFloatingMenuModel, parent: NSWindow, onPick: @escaping (Int) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.model = model
        self.parent = parent
        self.onPick = onPick
        self.onClose = onClose
    }

    // MARK: Showing

    private func show(from anchor: NSRect) {
        guard let parent else { return }
        // Measured twice: once for the width the rows want, then at the width it will have, for
        // the height (the footer's sample line never widens it; see `MenuList.footer`).
        let hosting = NSHostingView(rootView: MenuList(model: model, width: nil))
        // Its own size only: no min or max constraints for the panel to be held to.
        hosting.sizingOptions = [.intrinsicContentSize]
        let margins = MenuList.margins
        let natural = hosting.fittingSize.width - margins.leading - margins.trailing
        let width = ceil(max(natural, model.minWidth))
        hosting.rootView = MenuList(model: model, width: width)
        let size = hosting.fittingSize
        var height = size.height - margins.top - margins.bottom

        // Below the box when it fits in the window, above it when only that fits (Language, at
        // the foot of Capture), below again when neither does.
        let gap: CGFloat = 6
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        let window = parent.frame
        // A long list scrolls inside the menu, which opens on the choice in force.
        let fitted = MenuFit.height(wanted: height, screen: screen.height)
        if fitted < height {
            model.open(viewport: fitted - (height - model.contentHeight))
            height = fitted
        }
        let belowTop = anchor.minY - gap
        let aboveBottom = anchor.maxY + gap
        let fitsBelow = belowTop - height >= max(window.minY + 8, screen.minY)
        let fitsAbove = aboveBottom + height <= min(window.maxY - 8, screen.maxY)
        let opensUp = !fitsBelow && fitsAbove
        var x = anchor.maxX - width
        x = min(max(x, screen.minX + 4), screen.maxX - width - 4)
        let y = max(opensUp ? aboveBottom : belowTop - height, screen.minY + 4)
        let frame = NSRect(
            x: x - margins.leading, y: y - margins.bottom, width: size.width,
            height: height + margins.top + margins.bottom)

        let root = RootView(hosting: hosting)
        root.rowAt = { [weak self] point in self?.row(at: point) }
        root.hovered = { [weak self] row in self?.hover(row) }
        root.picked = { [weak self] row in self?.pick(row) }
        root.scrolled = { [weak self] by, row in
            self?.model.scroll(by: by)
            self?.hover(row())
        }
        panel.contentView = root
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true

        // Slides in toward its box: down from just under it, or up from just over it.
        let slide = reduceMotion ? 0 : CGFloat(MotionToken.menuSlide) * (opensUp ? -1 : 1)
        panel.setFrame(frame.offsetBy(dx: 0, dy: slide), display: false)
        panel.alphaValue = 0
        parent.addChildWindow(panel, ordered: .above)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? MotionToken.reducedDuration : MotionToken.menuOpen
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().alphaValue = 1
            if slide != 0 { panel.animator().setFrame(frame, display: true) }
        }
        listen()
    }

    // MARK: Closing

    /// Closes the menu, fading it unless `animated` is false. Safe to call more than once.
    func close(animated: Bool = true) {
        guard !finished else { return }
        finished = true
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if Self.current === self { Self.current = nil }
        onClose()
        let panel = self.panel
        guard animated else {
            parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? MotionToken.reducedDuration : MotionToken.menuClose
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak parent = self.parent] in
            MainActor.assumeIsolated {
                parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        })
    }

    /// What a monitor does with the event it was shown.
    private enum Verdict: Sendable { case pass, spend }

    private func listen() {
        let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            let window = event.window
            let verdict = MainActor.assumeIsolated { self?.click(in: window) ?? .pass }
            return verdict == .spend ? nil : event
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            let modified = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            let verdict = MainActor.assumeIsolated { self?.key(code, modified: modified) ?? .pass }
            return verdict == .spend ? nil : event
        }
        let scrolls = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated {
                if let self, window !== self.panel { self.close() }
            }
            return event
        }
        monitors = [clicks, keys, scrolls].compactMap { $0 }

        let center = NotificationCenter.default
        let closeNow: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        observers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: parent, queue: .main, using: closeNow),
            center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main, using: closeNow),
            center.addObserver(forName: NSWindow.didResizeNotification, object: parent, queue: .main, using: closeNow),
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: closeNow),
        ]
    }

    /// A click outside the menu closes it. In the Settings window the click is spent on that, as
    /// a menu's is, so it does not also press whatever was under it (the box itself included,
    /// which would open the menu again); in another window it goes on.
    private func click(in window: NSWindow?) -> Verdict {
        if window === panel { return .pass }
        close()
        return window === parent ? .spend : .pass
    }

    private func key(_ code: UInt16, modified: Bool) -> Verdict {
        guard !picking else { return .spend }
        if modified {
            close()
            return .pass
        }
        switch code {
        case 125: model.byKey { $0.move(by: 1) }  // ↓
        case 126: model.byKey { $0.move(by: -1) }  // ↑
        case 115, 116: model.byKey { $0.moveToStart() }  // Home, Page Up
        case 119, 121: model.byKey { $0.moveToEnd() }  // End, Page Down
        case 36, 76, 49:  // Return, Enter, Space
            if let row = model.cursor.target(chosen: model.chosen) { pick(row) } else { close() }
        case 53: close()  // Escape
        case 48:  // Tab moves on, and the menu closes behind it.
            close()
            return .pass
        default: break
        }
        // Anything else is spent while the menu is up, as it is in a menu.
        return .spend
    }

    // MARK: Pointer and picking

    /// The row under `point`, in the root view's (flipped) coordinates.
    private func row(at point: NSPoint) -> Int? {
        let margins = MenuList.margins
        let x = point.x - margins.leading
        let y = point.y - margins.top - MenuList.inset
        guard x >= 0, x <= panel.frame.width - margins.leading - margins.trailing, y >= 0 else { return nil }
        return model.row(atY: y)
    }

    private func hover(_ row: Int?) {
        let at = NSEvent.mouseLocation
        guard pointer.isMoving(x: at.x, y: at.y), !picking, model.cursor.highlighted != row else { return }
        model.cursor.hover(row)
    }

    /// The check moves to the row picked and draws in, then the menu closes and the pick is
    /// handed on; the saved tick beside the row follows once the save lands (D7). Picking the
    /// choice already in force only closes the menu.
    private func pick(_ row: Int) {
        guard !picking, !finished, model.rows.indices.contains(row) else { return }
        picking = true
        guard row != model.chosen else {
            onPick(row)
            return close()
        }
        model.cursor.hover(row)
        model.chosen = row
        DispatchQueue.main.asyncAfter(deadline: .now() + MotionToken.menuPickHold) { [self] in
            onPick(row)
            close()
        }
    }

    // MARK: - The window

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Takes every pointer event over the menu, so the rows need no tracking of their own (a
    /// window that is never key gets no SwiftUI hover), and hands the SwiftUI list only state.
    private final class RootView: NSView {
        var rowAt: (NSPoint) -> Int? = { _ in nil }
        var hovered: (Int?) -> Void = { _ in }
        var picked: (Int) -> Void = { _ in }
        /// How far, and the row under the pointer once it has.
        var scrolled: (CGFloat, () -> Int?) -> Void = { _, _ in }

        init(hosting: NSView) {
            super.init(frame: .zero)
            hosting.translatesAutoresizingMaskIntoConstraints = true
            hosting.autoresizingMask = [.width, .height]
            addSubview(hosting)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            subviews.forEach { $0.frame = bounds }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(convert(point, from: superview)) ? self : nil
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self))
        }

        private func row(_ event: NSEvent) -> Int? { rowAt(convert(event.locationInWindow, from: nil)) }

        override func mouseEntered(with event: NSEvent) { hovered(row(event)) }
        override func mouseMoved(with event: NSEvent) { hovered(row(event)) }
        override func mouseDragged(with event: NSEvent) { hovered(row(event)) }
        override func mouseExited(with event: NSEvent) { hovered(nil) }

        override func scrollWheel(with event: NSEvent) { scrolled(-event.scrollingDeltaY) { row(event) } }

        /// Taken, so the press is not passed on, and `mouseUp` comes here.
        override func mouseDown(with event: NSEvent) {}

        /// A row is picked where the button comes up, as in a menu; a press that started on the
        /// footer or the padding and ends on a row picks it too.
        override func mouseUp(with event: NSEvent) {
            if let row = row(event) { picked(row) }
        }
    }

    // MARK: - The list

    /// What the panel draws. Every size it has is here, because `row(at:)` works from them.
    fileprivate struct MenuList: View {
        @ObservedObject var model: SettingsFloatingMenuModel
        /// Nil while the panel measures the width the rows want.
        let width: CGFloat?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// Room around the menu for its shadow, which falls mostly downward.
        static let margins = EdgeInsets(top: 18, leading: 30, bottom: 44, trailing: 30)
        static let inset: CGFloat = 5
        static let rowHeight: CGFloat = 30
        static let headingHeight: CGFloat = 24
        static let dividerHeight: CGFloat = 9
        static let footerHeight: CGFloat = 32
        static let minimumWidth: CGFloat = 180

        /// The highlight's glide: quick, settling without passing its row.
        private static let glide: Animation = .timingCurve(0.2, 0.85, 0.25, 1, duration: MotionToken.menuGlide)

        var body: some View {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(model.rows.enumerated()), id: \.offset) { index, row in
                        if row.divided { divider }
                        if let heading = row.heading { self.heading(heading) }
                        MenuRow(row: row, chosen: model.chosen == index)
                    }
                }
                .background(alignment: .top) { highlight }
                .offset(y: -model.scrolled)
                .frame(height: model.viewport, alignment: .top)
                .clipped()
                .padding(Self.inset)
                if model.hasSamples { footer }
            }
            .frame(width: width)
            .background { Chrome() }
            .padding(Self.margins)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.label)
        }

        private var divider: some View {
            Rectangle()
                .fill(ReaderTheme.line)
                .frame(height: 1)
                .padding(.horizontal, 7)
                .frame(height: Self.dividerHeight)
                .accessibilityHidden(true)
        }

        private func heading(_ title: String) -> some View {
            Text(title)
                .font(ReaderTheme.Size.axis)
                .foregroundStyle(ReaderTheme.muted)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, minHeight: Self.headingHeight, maxHeight: Self.headingHeight, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }

        /// One wash that moves from row to row rather than a wash per row, so it glides. Under
        /// Reduce Motion it jumps and only fades.
        private var highlight: some View {
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment, style: .continuous)
                .fill(ReaderTheme.active.opacity(0.8))
                .frame(height: Self.rowHeight)
                .offset(y: model.top(of: model.cursor.index))
                .opacity(model.cursor.visible ? 1 : 0)
                .animation(reduceMotion ? nil : Self.glide, value: model.cursor.index)
                .animation(
                    Theme.Motion.wash(entering: model.cursor.visible, reduceMotion: reduceMotion),
                    value: model.cursor.visible)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }

        /// Language's sample line, in the language under the pointer or the keys. Drawn as an
        /// overlay, so a long line is cut short rather than widening the menu.
        private var footer: some View {
            VStack(spacing: 0) {
                Rectangle().fill(ReaderTheme.line).frame(height: 1)
                Color.clear
                    .frame(height: Self.footerHeight - 1)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        Text(model.sample)
                            .font(ReaderTheme.Size.small.italic())
                            .foregroundStyle(ReaderTheme.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 14)
                            .id(model.sample)
                            .transition(.opacity)
                    }
                    .animation(Theme.Motion.crossfade, value: model.sample)
            }
        }
    }

    private struct MenuRow: View {
        let row: Row
        let chosen: Bool

        var body: some View {
            HStack(spacing: 10) {
                Text(row.title)
                    .font(chosen ? ReaderTheme.Size.control.weight(.medium) : ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 14)
                if let aside = row.aside {
                    Text(aside)
                        .font(ReaderTheme.Size.small)
                        .foregroundStyle(ReaderTheme.muted)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                MenuCheck(drawn: chosen)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: MenuList.rowHeight)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.title)
            .accessibilityValue(row.aside ?? "")
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        }
    }

    /// The terracotta check, which draws itself in along its stroke on the row picked and
    /// undraws on the one left. Under Reduce Motion it fades instead.
    private struct MenuCheck: View {
        let drawn: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private static let draw: Animation = .timingCurve(0.65, 0, 0.35, 1, duration: 0.22).delay(0.04)

        var body: some View {
            CheckStroke()
                .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                .stroke(ReaderTheme.accentInk, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .opacity(drawn || !reduceMotion ? 1 : 0)
                .frame(width: 14, height: 14)
                .animation(reduceMotion ? Theme.Motion.crossfade : Self.draw, value: drawn)
                .accessibilityHidden(true)
        }
    }

    /// The prototype's tick, on a 14-point square.
    private struct CheckStroke: Shape {
        func path(in rect: CGRect) -> Path {
            let unit = min(rect.width, rect.height) / 14
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + 3 * unit, y: rect.minY + 7.3 * unit))
            path.addLine(to: CGPoint(x: rect.minX + 5.8 * unit, y: rect.minY + 10 * unit))
            path.addLine(to: CGPoint(x: rect.minX + 11 * unit, y: rect.minY + 4.2 * unit))
            return path
        }
    }

    /// Frosted glass with a hairline and a soft, layered shadow. The shadow is drawn by shapes
    /// cut out where the glass is, so it never darkens the glass from behind.
    private struct Chrome: View {
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.card, style: .circular)
            ZStack {
                ZStack {
                    shape.fill(Color.black).shadow(color: Color.black.opacity(0.05), radius: 1, y: 1)
                    shape.fill(Color.black).shadow(color: Color.black.opacity(0.10), radius: 7, y: 5)
                    shape.fill(Color.black).shadow(color: Color.black.opacity(0.18), radius: 22, y: 14)
                }
                .mask {
                    ZStack {
                        Rectangle().padding(-80)
                        shape.blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
                Glass(cornerRadius: ReaderTheme.Radius.card)
                shape.fill(ReaderTheme.surface.opacity(0.5))
                shape.strokeBorder(ReaderTheme.text.opacity(0.14), lineWidth: 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The system's popover glass, blurring whatever is behind the window.
    private struct Glass: NSViewRepresentable {
        let cornerRadius: CGFloat

        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .popover
            view.blendingMode = .behindWindow
            view.state = .active
            view.maskImage = Self.mask(cornerRadius)
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}

        private static func mask(_ radius: CGFloat) -> NSImage {
            let edge = radius * 2 + 1
            let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return true
            }
            image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            image.resizingMode = .stretch
            return image
        }
    }
}

/// What the panel's list is drawn from.
@MainActor
final class SettingsFloatingMenuModel: ObservableObject {
    let label: String
    let rows: [SettingsFloatingMenu.Row]
    /// Language's sample line per row; empty, or all nil, for every other menu.
    let samples: [String?]
    let minWidth: CGFloat
    @Published var cursor: MenuCursor
    @Published var chosen: Int?
    /// The rows' height on screen when they do not all fit; nil when they do.
    @Published private(set) var viewport: CGFloat?
    @Published private(set) var scrolled: CGFloat = 0
    /// Each row's top, under its heading or hairline.
    private let tops: [CGFloat]
    let contentHeight: CGFloat

    init(label: String, rows: [SettingsFloatingMenu.Row], samples: [String?], chosen: Int?, byKeyboard: Bool, minWidth: CGFloat) {
        self.label = label
        self.rows = rows
        self.samples = samples
        self.minWidth = minWidth
        self.chosen = chosen
        cursor = MenuCursor(count: rows.count, chosen: chosen, showing: byKeyboard)
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for row in rows {
            if row.divided { y += SettingsFloatingMenu.MenuList.dividerHeight }
            if row.heading != nil { y += SettingsFloatingMenu.MenuList.headingHeight }
            tops.append(y)
            y += SettingsFloatingMenu.MenuList.rowHeight
        }
        self.tops = tops
        contentHeight = y
    }

    func top(of row: Int) -> CGFloat { tops.indices.contains(row) ? tops[row] : 0 }

    /// The row at a height inside the rows' area; nil on a heading, a hairline or past the end.
    func row(atY y: CGFloat) -> Int? {
        if let viewport, y > viewport { return nil }
        let y = y + scrolled
        return tops.firstIndex { y >= $0 && y < $0 + SettingsFloatingMenu.MenuList.rowHeight }
    }

    /// Only `viewport` of the rows shows, around the choice in force.
    func open(viewport: CGFloat) {
        self.viewport = viewport
        scrolled = MenuFit.opening(
            top: chosen.map { top(of: $0) }, rowHeight: SettingsFloatingMenu.MenuList.rowHeight,
            viewport: viewport, content: contentHeight)
    }

    func scroll(by distance: CGFloat) {
        guard let viewport else { return }
        scrolled = min(max(0, scrolled + distance), max(0, contentHeight - viewport))
    }

    /// Moves the highlight by the keys, keeping it in view.
    func byKey(_ move: (inout MenuCursor) -> Void) {
        move(&cursor)
        guard let viewport else { return }
        let row = top(of: cursor.index), bottom = row + SettingsFloatingMenu.MenuList.rowHeight
        // The first row brings its heading with it, so Home and ↑ reach the list's top.
        let top = cursor.index == 0 ? 0 : row
        if top < scrolled { scroll(by: top - scrolled) }
        if bottom > scrolled + viewport { scroll(by: bottom - scrolled - viewport) }
    }

    var hasSamples: Bool { samples.contains { $0 != nil } }

    /// The sample for the highlighted row, or for the choice in force when nothing is.
    var sample: String {
        let row = cursor.highlighted ?? chosen ?? 0
        return samples.indices.contains(row) ? samples[row] ?? "" : ""
    }
}

// MARK: - The value box's anchor

/// Holds the AppKit view under a `SettingsMenu` value box, so the menu knows where to open.
final class SettingsMenuAnchorBox {
    weak var view: NSView?
}

/// An empty view behind the value box that tells `SettingsMenuAnchorBox` where it is. It never
/// takes a click: a plain `NSView` behind a SwiftUI button would otherwise get the button's.
struct SettingsMenuAnchor: NSViewRepresentable {
    let box: SettingsMenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = PassThrough()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }

    private final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
