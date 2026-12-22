import SwiftUI
import WorklensCore

/// Esc on a Settings page closes the newest thing open on it before it leaves the page: an inline
/// question answers Cancel, the date pickers fold, a half-typed new project goes away. Whatever
/// opens registers here with `.settingsEscapeLayer`; `SettingsPage`'s key monitor asks this first.
/// A field with the caret, an open menu, a sheet and the connect panel keep their own Esc.
@MainActor
final class SettingsEscapeStack {
    static let shared = SettingsEscapeStack()

    private var layers = EscapeLayers()
    private var actions: [UUID: () -> Void] = [:]

    func open(_ id: UUID, _ action: @escaping () -> Void) {
        layers.opened(id)
        actions[id] = action
    }

    /// A redraw hands over a closure that sees the current state; the order stays as it was.
    func refresh(_ id: UUID, _ action: @escaping () -> Void) {
        guard actions[id] != nil else { return }
        actions[id] = action
    }

    func close(_ id: UUID) {
        layers.closed(id)
        actions[id] = nil
    }

    /// Closes the newest open thing. False when nothing is open.
    func pressTop() -> Bool {
        guard let id = layers.top, let action = actions[id] else { return false }
        action()
        return true
    }
}

private struct SettingsEscapeLayer: ViewModifier {
    let isOpen: Bool
    let close: () -> Void
    @State private var id = UUID()
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let press = {
            // Working on it (a delete counting down): Esc neither cancels it nor leaves the page.
            guard isEnabled else { return }
            // Gone from the stack at once, so a second Esc during the fold leaves the page.
            SettingsEscapeStack.shared.close(id)
            close()
        }
        let _ = SettingsEscapeStack.shared.refresh(id, press)
        content
            .onAppear { if isOpen { SettingsEscapeStack.shared.open(id, press) } }
            .onChange(of: isOpen) { _, open in
                if open {
                    SettingsEscapeStack.shared.open(id, press)
                } else {
                    SettingsEscapeStack.shared.close(id)
                }
            }
            .onDisappear { SettingsEscapeStack.shared.close(id) }
    }
}

extension View {
    /// While `isOpen`, Esc runs `close` instead of leaving Settings.
    func settingsEscapeLayer(isOpen: Bool = true, close: @escaping () -> Void) -> some View {
        modifier(SettingsEscapeLayer(isOpen: isOpen, close: close))
    }
}
