import AppKit
import SwiftUI

private struct ReaderOverlayOpenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the month or the ⌘F field is open over the page: Esc is theirs then, before a
    /// pinned card's, a kept legend entry's or Back to week's.
    var readerOverlayOpen: Bool {
        get { self[ReaderOverlayOpenKey.self] }
        set { self[ReaderOverlayOpenKey.self] = newValue }
    }
}

/// Esc on a reading page: lets go of a kept legend entry on Weeks, goes back to the week on a day
/// Weeks opened. A local key monitor rather than a `.keyboardShortcut(.escape)` button, for the
/// reason Settings' is one: a key equivalent fires before anything else in the window sees the key.
struct ReaderEscape: NSViewRepresentable {
    let isActive: Bool
    /// Returns whether Esc was used, so one with nothing to do here goes on to whatever else
    /// wants it.
    let action: () -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.update(action: isActive && !context.environment.readerOverlayOpen ? action : nil)
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.update(action: isActive && !context.environment.readerOverlayOpen ? action : nil)
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.update(action: nil) }

    final class MonitorView: NSView {
        private var action: (() -> Bool)?
        private var monitor: Any?

        func update(action: (() -> Bool)?) {
            self.action = action
            if action != nil, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, let window = self.window, event.window === window,
                          // One press, one layer: a held key does not go on to the next.
                          event.keyCode == 53, !event.isARepeat,
                          event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                          !(window.firstResponder is NSText), window.attachedSheet == nil
                    else { return event }
                    return self.action?() == true ? nil : event
                }
            } else if action == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
