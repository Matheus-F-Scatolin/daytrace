import AppKit
import Carbon.HIToolbox
import SwiftUI
import WorklensCore

// MARK: - The recorder

/// Click or press Space, press a combination, done. The replacement for
/// `KeyboardShortcuts.Recorder` — see `GlobalHotkey.swift` for why that dependency is gone.
///
/// F5: the binding is drawn as keycaps. Listening, the border pulses and ghost caps ⌃ ⌥ ⇧ ⌘
/// light up as you hold them; a finished combination stamps in. A combination is offered to
/// `onRecord` before anything is saved: when it answers false (a bare key, Daytrace's other
/// shortcut, another app's) the recorder shakes and keeps the binding it had, and the row says
/// why. Under Reduce Motion the pulse, the stamp and the shake are left out; colours crossfade.
///
/// The keys still go through an AppKit control laid over the caps, because the point is to catch
/// the raw `keyDown` **including** the modifiers and *without* letting it reach the menu system:
/// a recorder that fires ⌘Q while you are trying to bind it is not a recorder.
struct HotkeyRecorder: View {
    var spec: HotkeySpec?
    @Binding var isRecording: Bool
    /// What VoiceOver calls it: "Pause or resume shortcut", "Open Daytrace shortcut".
    var label = String(localized: "Pause or resume shortcut", comment: "VoiceOver")
    /// A combination caught, or nil for a key pressed with no modifier. True when it was taken.
    var onRecord: (HotkeySpec?) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var listening = false
    @State private var held: Set<HotkeyRecording.Modifier> = []
    /// Bumped when a binding lands, so its caps are new views; `stamping` while they drop in.
    @State private var stamp = 0
    @State private var stamping = false
    @State private var shakes = 0

    var body: some View {
        HStack(spacing: 3) {
            if listening {
                ghostCaps
            } else if let spec {
                caps(spec)
            } else {
                Text(HotkeyRecording.clickToSet)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(minWidth: 74, minHeight: 26)
        .background { capFace }
        .background { if listening && !reduceMotion { PulseRing() } }
        .overlay {
            Control(
                spec: spec,
                label: label,
                onListening: { value in
                    withAnimation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)) {
                        listening = value
                        held = []
                    }
                    isRecording = value
                },
                onHeld: { modifiers in
                    withAnimation(Theme.Motion.animation(.press, reduceMotion: reduceMotion)) { held = modifiers }
                },
                onPress: press
            )
        }
        .keyframeAnimator(initialValue: 0.0, trigger: shakes) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-6, duration: 0.076)
                LinearKeyframe(5, duration: 0.076)
                LinearKeyframe(-3, duration: 0.076)
                LinearKeyframe(2, duration: 0.076)
                LinearKeyframe(0, duration: 0.076)
            }
        }
        .onChange(of: spec) { old, new in
            // Recorded or Reset: either way the new caps stamp in where the old ones stood.
            guard old != new else { return }
            stamping = !reduceMotion
            stamp += 1
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                stamping = false
            }
        }
    }

    private func press(_ recorded: HotkeySpec?) {
        let taken = onRecord(recorded)
        // Under Reduce Motion the note alone says it was refused.
        if !taken, !reduceMotion { shakes += 1 }
    }

    // MARK: Drawing

    /// #286: the prototype's key cap — the field colour, a hairline and a one-point line under
    /// it — and the terracotta outline while it listens.
    private var capFace: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
        return shape.fill(ReaderTheme.line)
            .offset(y: 1)
            .overlay {
                shape.fill(ReaderTheme.field)
                    .overlay(shape.strokeBorder(listening ? ReaderTheme.accent : ReaderTheme.line))
            }
    }

    private func caps(_ spec: HotkeySpec) -> some View {
        ForEach(Array(spec.keyCaps.enumerated()), id: \.offset) { index, cap in
            Keycap(text: cap, stamped: stamping, delay: Double(index) * 0.045)
        }
        .id(stamp)
    }

    private var ghostCaps: some View {
        Group {
            ForEach(HotkeyRecording.Modifier.allCases, id: \.self) { modifier in
                Keycap(text: modifier.glyph, ghost: true, held: held.contains(modifier))
            }
            Keycap(text: "…", ghost: true)
                .accessibilityHidden(true)
        }
    }
}

/// One keycap: a small raised key, or (`ghost`) a dashed outline that fills with the accent
/// while its modifier is held. `stamped` drops it in from above, `delay` after its neighbour.
private struct Keycap: View {
    let text: String
    var ghost = false
    var held = false
    var stamped = false
    var delay = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip)
        let pops = held && !reduceMotion
        Text(text)
            .font(ReaderTheme.Size.chip.weight(.medium))
            .foregroundStyle(held ? Color.white : ghost ? ReaderTheme.faint : ReaderTheme.text)
            .padding(.horizontal, 4)
            .frame(minWidth: 19, minHeight: 19)
            .background {
                if held {
                    shape.fill(ReaderTheme.accent)
                } else if ghost {
                    shape.strokeBorder(ReaderTheme.line, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                } else {
                    shape.fill(ReaderTheme.bar).offset(y: 1)
                        .overlay { shape.fill(ReaderTheme.surface).overlay(shape.strokeBorder(ReaderTheme.line)) }
                }
            }
            // A modifier going down pops its ghost cap, 0.8 back to 1.
            .keyframeAnimator(initialValue: 1.0, trigger: held) { content, scale in
                content.scaleEffect(pops ? scale : 1)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(0.8, duration: 0.01)
                    SpringKeyframe(1, duration: 0.24, spring: Theme.Motion.spring(.lift))
                }
            }
            .scaleEffect(stamped && !landed ? 1.35 : 1)
            .offset(y: stamped && !landed ? -3 : 0)
            .opacity(stamped && !landed ? 0 : 1)
            .onAppear {
                guard stamped else { return }
                withAnimation(Theme.Motion.animation(.lift).delay(delay)) { landed = true }
            }
    }
}

/// The listening pulse: a ring that spreads out from the border and fades, every 1.4 s.
private struct PulseRing: View {
    var body: some View {
        PhaseAnimator([false, true]) { spread in
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                .strokeBorder(ReaderTheme.accent.opacity(spread ? 0 : 0.45), lineWidth: spread ? 1 : 3)
                .padding(spread ? -6 : 0)
        } animation: { spread in
            spread ? .easeOut(duration: 1.4) : nil
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The keys

extension HotkeyRecorder {
    /// The AppKit half: focus, the keys, and what VoiceOver hears. It draws nothing but its
    /// focus ring; the caps under it are SwiftUI.
    struct Control: NSViewRepresentable {
        var spec: HotkeySpec?
        var label: String
        var onListening: (Bool) -> Void
        var onHeld: (Set<HotkeyRecording.Modifier>) -> Void
        var onPress: (HotkeySpec?) -> Void

        func makeNSView(context: Context) -> RecorderView {
            let view = RecorderView()
            update(view)
            return view
        }

        func updateNSView(_ view: RecorderView, context: Context) { update(view) }

        private func update(_ view: RecorderView) {
            view.onListening = onListening
            view.onHeld = onHeld
            view.onPress = onPress
            view.spec = spec
            view.label = label
        }
    }

    /// #154: an `NSControl` with a role, a label and a value, reachable and operable from the
    /// keyboard alone. It used to be a plain `NSView` that only `mouseDown` could start, which
    /// left the one global control the app has unusable to VoiceOver and to Full Keyboard
    /// Access — on a kill switch, of all things.
    final class RecorderView: NSControl {
        var onListening: ((Bool) -> Void)?
        var onHeld: ((Set<HotkeyRecording.Modifier>) -> Void)?
        var onPress: ((HotkeySpec?) -> Void)?
        var label = ""

        var spec: HotkeySpec? {
            didSet {
                guard spec != oldValue else { return }
                cachedKeyName = nil
                // Covers a fresh recording, a refused one and Reset: either way the value a
                // screen reader last read may no longer be what the control says.
                NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }

        private var listening = false
        /// #286: whether it is waiting for a combination — the Settings page leaves Esc alone
        /// while it is, because Esc is how a recording is cancelled.
        var isListening: Bool { listening }
        /// `HotkeySpec.display` asks Text Input Services for the letter the active layout puts on
        /// the key, which is too much to do on every accessibility query.
        private var cachedKeyName: String?
        private var layoutObserver: NSObjectProtocol?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            focusRingType = .default
            // Switching to AZERTY while Settings is open changes the letter on the key.
            layoutObserver = NotificationCenter.default.addObserver(
                forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.cachedKeyName = nil }
            }
        }

        required init?(coder: NSCoder) { nil }

        deinit {
            if let layoutObserver { NotificationCenter.default.removeObserver(layoutObserver) }
        }

        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }

        // MARK: Accessibility

        /// `⌥⇧P`, or "not set" when nothing is bound.
        private var valueText: String {
            guard let spec else { return HotkeyRecording.unsetValue }
            if let cachedKeyName { return cachedKeyName }
            let text = spec.display
            cachedKeyName = text
            return text
        }

        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { listening ? HotkeyRecording.listening : label }
        override func accessibilityValue() -> Any? { valueText }
        override func accessibilityHelp() -> String? { HotkeyRecording.accessibilityHelp }
        override func isAccessibilityElement() -> Bool { true }

        override func accessibilityPerformPress() -> Bool {
            startListening()
            return true
        }

        // MARK: Keyboard and mouse

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }

        override func mouseDown(with event: NSEvent) { startListening() }

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { needsDisplay = true }
            return ok
        }

        override func resignFirstResponder() -> Bool {
            stopListening()
            return true
        }

        override func keyDown(with event: NSEvent) {
            // Focused but idle: Space and Return do what a click does. Before #154 they fell
            // through here and a keyboard user could never start the recorder at all.
            guard listening else {
                let bare = event.modifierFlags
                    .intersection(.deviceIndependentFlagsMask)
                    .isEmpty
                if bare, event.keyCode == UInt16(kVK_Space) || event.keyCode == UInt16(kVK_Return) {
                    startListening()
                    return
                }
                return super.keyDown(with: event)
            }
            // ⎋ leaves the binding alone — the escape hatch from a recorder that is listening.
            if event.keyCode == UInt16(kVK_Escape) {
                stopListening()
                return
            }
            guard let recorded = HotkeySpec(event: event) else {
                // No modifier: it would take that key from every app. Refused, still listening.
                onPress?(nil)
                return
            }
            stopListening()
            // The caller decides: it saves the combination, or refuses it and the caps keep the
            // binding they had. Focus stays here either way, so a keyboard user hears the
            // outcome and can record again without tabbing back.
            onPress?(recorded)
        }

        /// F5: held modifiers light the ghost caps. A preview only: a bare ⌥ is not a shortcut,
        /// so this never records anything.
        override func flagsChanged(with event: NSEvent) {
            guard listening else { return super.flagsChanged(with: event) }
            onHeld?(HotkeySpec.modifiers(of: event.modifierFlags))
        }

        private func startListening() {
            guard !listening else { return }
            listening = true
            onListening?(true)
            // Guarded: making an already-first responder first again would resign it first, and
            // `resignFirstResponder` is what stops listening.
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            NSAccessibility.post(element: self, notification: .titleChanged)
        }

        private func stopListening() {
            guard listening else { return }
            listening = false
            onListening?(false)
            NSAccessibility.post(element: self, notification: .titleChanged)
        }

        // MARK: Focus ring

        override var focusRingMaskBounds: NSRect { bounds }

        override func drawFocusRingMask() {
            let radius = ReaderTheme.Radius.segment
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius).fill()
        }

        override func draw(_ dirtyRect: NSRect) {}
    }
}

// MARK: - Keycaps for a binding

extension HotkeySpec {
    /// F5: the binding as keycaps, `["⌥", "⇧", "P"]`. Asks the keyboard layout for the key's
    /// letter, so not from a draw pass.
    var keyCaps: [String] {
        var modifiers: Set<HotkeyRecording.Modifier> = []
        if self.modifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if self.modifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if self.modifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        if self.modifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        return HotkeyRecording.caps(modifiers, key: HotkeySpec.keyName(keyCode))
    }

    /// The modifiers held in a key event, for the recorder's ghost caps.
    static func modifiers(of flags: NSEvent.ModifierFlags) -> Set<HotkeyRecording.Modifier> {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var held: Set<HotkeyRecording.Modifier> = []
        if flags.contains(.control) { held.insert(.control) }
        if flags.contains(.option) { held.insert(.option) }
        if flags.contains(.shift) { held.insert(.shift) }
        if flags.contains(.command) { held.insert(.command) }
        return held
    }
}
