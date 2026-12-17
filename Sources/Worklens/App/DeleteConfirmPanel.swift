import AppKit
import SwiftUI
import WorklensCore

/// A10: the menu's Delete confirm, in Daytrace's own ivory rather than a stock caution alert.
///
/// A small panel drops from the top of the screen under the pointer — which, a moment after a
/// menu-bar menu closed, is under the Daytrace icon — reading "Delete the last hour?" over "42
/// screenshots and what they describe.", with Cancel and a red Delete. Return deletes and Escape
/// cancels, as in every Mac sheet; the old ⌘Return guard was there because a stock alert's
/// default button could be fired by a stray Return before anyone read it, and this panel names
/// the stretch and the count in the title Return answers.
///
/// Modal, and answers a Bool, like `AppModel.confirm`: the erase waits for it.
@MainActor
enum DeleteConfirmPanel {
    static func run(_ copy: DeleteConfirm) -> Bool {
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
        return answer
    }

    /// Under the menu bar, centred on the pointer's x and kept on its screen.
    private static func place(_ panel: NSPanel, size: NSSize) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return panel.center() }
        let margin: CGFloat = 8
        let x = min(max(mouse.x - size.width / 2, frame.minX + margin), frame.maxX - size.width - margin)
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
