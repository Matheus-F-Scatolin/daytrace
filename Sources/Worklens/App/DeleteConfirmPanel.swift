import AppKit
import SwiftUI
import WorklensCore

/// A10: the menu's Delete confirm, in Daytrace's own ivory rather than a stock caution alert.
///
/// A small panel drops from the top of the screen under the Daytrace icon, reading "Delete the
/// last hour?" over "42 screenshots and what they describe.", with Cancel and a red Delete. Return deletes and Escape
/// cancels, as in every Mac sheet; the old ⌘Return guard was there because a stock alert's
/// default button could be fired by a stray Return before anyone read it, and this panel names
/// the stretch and the count in the title Return answers.
///
/// The panel has to take the keyboard, so it brings Daytrace forward; once it has its answer,
/// either one, the app you were in gets the front back.
///
/// Modal, and answers a Bool, like `AppModel.confirm`: the erase waits for it.
@MainActor
enum DeleteConfirmPanel {
    static func run(_ copy: DeleteConfirm) -> Bool {
        let before = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 140),
            styleMask: [.borderless],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        var answer = false
        let finish: (Bool) -> Void = { yes in
            answer = yes
            NSApp.stopModal()
        }
        panel.onCancel = { finish(false) }
        let host = NSHostingView(rootView: DeleteConfirmView(copy: copy, finish: finish))
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(size)
        place(panel, size: size)

        // A10: the panel drops 8 pt into place as it fades in; under Reduce Motion it only fades.
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = panel.frame
        panel.alphaValue = 0
        if !reduce { panel.setFrame(target.offsetBy(dx: 0, dy: 8), display: false) }
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduce ? MotionToken.reducedDuration : 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            if !reduce { panel.animator().setFrame(target, display: true) }
        }
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        giveBackFront(to: before)
        return answer
    }

    /// Puts the app that was in front before the question back in front. Nothing to do when that
    /// was Daytrace itself (its own window was open), or when the app has quit meanwhile.
    private static func giveBackFront(to app: NSRunningApplication?) {
        guard let app, app != .current, !app.isTerminated else { return }
        // Since macOS 14 an app is brought forward only if the active one yields to it.
        NSApp.yieldActivation(to: app)
        app.activate()
    }

    /// Under the Daytrace icon, kept on its screen. `MenuBarExtra` hands out no `NSStatusItem`,
    /// but the icon still lives in a window of this app — the status bar's — so its frame says
    /// where the icon is, even when the menu was driven from the keyboard and the pointer is
    /// somewhere else. The pointer is the fallback for a macOS that stops showing that window.
    private static func place(_ panel: NSPanel, size: NSSize) {
        let icon = NSApp.windows.first { window in
            window.isVisible && String(describing: type(of: window)).contains("StatusBarWindow")
        }?.frame
        let anchor = icon.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return panel.center() }
        let margin: CGFloat = 8
        let x = min(max(anchor.x - size.width / 2, frame.minX + margin), frame.maxX - size.width - margin)
        panel.setFrameOrigin(NSPoint(x: x, y: frame.maxY - size.height - margin))
    }
}

/// A borderless panel that can still take the keyboard, and hears Escape.
private final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private struct DeleteConfirmView: View {
    let copy: DeleteConfirm
    let finish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(copy.title)
                .font(ReaderTheme.Size.rowTitle.weight(.semibold))
                .foregroundStyle(ReaderTheme.text)
            Text(copy.body)
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button(copy.cancel) { finish(false) }
                    .buttonStyle(.settings)
                    .keyboardShortcut(.cancelAction)
                Button(copy.confirm) { finish(true) }
                    .buttonStyle(.settingsDanger)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
                .fill(ReaderTheme.canvas)
                .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy.title)
    }
}
