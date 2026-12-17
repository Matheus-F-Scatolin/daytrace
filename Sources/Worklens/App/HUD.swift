import AppKit
import SwiftUI
import WorklensCore

/// A small overlay like the volume one (A9, A10, E9): the answer to something done away from any
/// window — the pause hotkey, a banner's Raise or Pause button, a delete from the menu. It shows
/// low on the screen the pointer is on, holds a moment and fades; it never takes focus and never
/// takes a click.
///
/// Two shapes. `state` is the lens and one word (`Paused`, `Capturing`), square, for a change of
/// state; `line` is a symbol and a short sentence (`Deleted 42 screenshots`) for an action that
/// finished. A second call while one is up changes it in place and restarts the hold.
///
/// It is also spoken: VoiceOver hears the same words, because an overlay nobody can see is the
/// one thing a HUD must not be.
@MainActor
final class HUD {
    static let shared = HUD()

    enum Content: Equatable {
        /// The lens with the state's badge, and its word.
        case state(MenuIcon, String)
        /// An SF Symbol and a sentence of about 40 characters.
        case line(symbol: String, text: String)

        var spoken: String {
            switch self {
            case let .state(_, word): return word
            case let .line(_, text): return text
            }
        }
    }

    private let model = HUDModel()
    private var panel: NSPanel?
    private var hold: Task<Void, Never>?

    /// The panel is sized for the wider of the two shapes, with room for a pt-BR failure line
    /// ("Não foi possível aumentar o orçamento de hoje"), and is clear everywhere else.
    private static let panelSize = NSSize(width: 420, height: 160)

    func show(_ content: Content) {
        let panel = panel ?? makePanel()
        self.panel = panel
        if !model.shown || !panel.isVisible {
            position(panel)
            panel.orderFrontRegardless()
        }
        model.present(content)
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: content.spoken,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        hold?.cancel()
        hold = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(MenuBarMotion.hudHold))
            guard let self, !Task.isCancelled else { return }
            self.model.dismiss()
            try? await Task.sleep(for: .seconds(MenuBarMotion.hudFadeOut))
            guard !Task.isCancelled, !self.model.shown else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }

    /// Centred, low on the screen the pointer is on — where the volume overlay sits.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: frame.midX - Self.panelSize.width / 2,
            y: frame.minY + frame.height * 0.16)
        panel.setFrame(NSRect(origin: origin, size: Self.panelSize), display: false)
    }
}

@MainActor
private final class HUDModel: ObservableObject {
    @Published private(set) var content: HUD.Content?
    @Published private(set) var shown = false
    /// Bumped on each call, so a repeat while shown can answer with a small change of its own.
    @Published private(set) var revision = 0

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func present(_ next: HUD.Content) {
        if shown {
            withAnimation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)) {
                content = next
                revision += 1
            }
        } else {
            content = next
            withAnimation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion)) { shown = true }
        }
    }

    func dismiss() {
        withAnimation(.easeOut(duration: MenuBarMotion.hudFadeOut)) { shown = false }
    }
}

private struct HUDView: View {
    @ObservedObject var model: HUDModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let content = model.content {
                card(content)
                    // E9: scale 0.92 → 1 with the fade, or the fade alone under Reduce Motion.
                    .scaleEffect(model.shown || reduceMotion ? 1 : MenuBarMotion.hudEnterScale)
                    .opacity(model.shown ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func card(_ content: HUD.Content) -> some View {
        switch content {
        case let .state(icon, word):
            VStack(spacing: 10) {
                ZStack {
                    // The two lenses cross-fade when a second press flips the state.
                    ForEach([icon], id: \.self) { shownIcon in
                        lens(shownIcon).transition(.opacity)
                    }
                }
                .frame(width: 38, height: 38)
                Text(word)
                    .font(ReaderTheme.Size.rowTitle.weight(.medium))
                    .foregroundStyle(ReaderTheme.text)
                    .id(word)
                    .transition(.opacity)
            }
            .frame(width: 180, height: 120)
            .background(plate)
        case let .line(symbol, text):
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
                Text(text)
                    .font(ReaderTheme.Size.control.weight(.medium))
                    .foregroundStyle(ReaderTheme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(plate)
            .id(text)
            .transition(.opacity)
        }
    }

    /// The ivory plate, with the reader's own line and a soft shadow so it holds on any desktop.
    private var plate: some View {
        RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
            .fill(ReaderTheme.canvas.opacity(0.97))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
    }

    @ViewBuilder
    private func lens(_ icon: MenuIcon) -> some View {
        if let glyph = MenuBarGlyph.image(for: icon) {
            Image(nsImage: glyph)
                .renderingMode(.template)
                .resizable()
                .foregroundStyle(ReaderTheme.text)
        } else {
            Image(systemName: icon.rawValue)
                .resizable()
                .foregroundStyle(ReaderTheme.text)
        }
    }
}
