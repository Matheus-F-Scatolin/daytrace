import AppKit
import WorklensCore

/// The menu-bar icon, drawn rather than fetched.
///
/// `WorklensMark` defines one ring and seven things that sit inside it; this turns each into an
/// 18 pt template `NSImage`, which is the size AppKit gives a status item and the form that
/// lets macOS tint it — black on a light menu bar, white on a dark one, inverted while the menu
/// is open, and legible with Increase contrast on, none of which a coloured image gets right.
///
/// Drawn once per state and kept: `render()` runs on every counter refresh, and redrawing
/// seven bitmaps a minute for an icon that changes a few times a day would be silly.
@MainActor
enum MenuBarGlyph {
    /// #252: keyed on the state *and* the busy treatment, because busy no longer replaces the
    /// state — a paused app writing a report is two facts, and the cache has to hold both or
    /// the second one has nowhere to live.
    private struct Key: Hashable {
        let icon: MenuIcon
        let busy: Bool
    }

    private static var cache: [Key: NSImage] = [:]

    /// Nil when drawing failed, which is the caller's cue to fall back to `icon.rawValue`.
    static func image(for icon: MenuIcon, busy: Bool = false) -> NSImage? {
        let key = Key(icon: icon, busy: busy)
        if let cached = cache[key] { return cached }
        guard let drawn = draw(icon, busy: busy) else { return nil }
        cache[key] = drawn
        return drawn
    }

    private static func draw(_ icon: MenuIcon, busy: Bool) -> NSImage? {
        template { ctx, side in WorklensMark.drawGlyph(icon.badge, busy: busy, in: ctx, size: side) }
    }

    /// A1: the check that sits in the ring for a moment after the shutter. Kept like the states.
    static func check() -> NSImage? {
        if let checkImage { return checkImage }
        checkImage = template { ctx, side in WorklensMark.drawGlyph(.check, in: ctx, size: side) }
        return checkImage
    }

    private static var checkImage: NSImage?

    /// A1: one frame of the shutter blink. Not kept: eight of them are drawn per blink.
    static func shutter(dotScale: Double) -> NSImage? {
        template { ctx, side in WorklensMark.drawShutter(dotScale: CGFloat(dotScale), in: ctx, size: side) }
    }

    /// E9: `from` fading into `to`, `fraction` of the way. Still a template image: the blend is
    /// in the alpha channel, which is the shape, so macOS tints the frame like any other.
    static func blend(_ from: NSImage, into to: NSImage, fraction: Double) -> NSImage {
        let side = WorklensMark.glyphDesignSize
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let image = NSImage(size: rect.size, flipped: false) { _ in
            from.draw(in: rect, from: .zero, operation: .sourceOver, fraction: CGFloat(1 - fraction))
            to.draw(in: rect, from: .zero, operation: .sourceOver, fraction: CGFloat(fraction))
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func template(_ body: @escaping (CGContext, CGFloat) -> Void) -> NSImage? {
        let side = WorklensMark.glyphDesignSize
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Opaque black: a template image's alpha channel is the shape, and the colour is
            // macOS's to choose.
            ctx.setFillColor(.black)
            ctx.setStrokeColor(.black)
            body(ctx, side)
            return true
        }
        image.isTemplate = true
        // A blank square in the menu bar is worse than the wrong symbol, so make it draw once
        // here where the failure can still be answered with the SF Symbol.
        var bounds = CGRect(origin: .zero, size: image.size)
        guard image.cgImage(forProposedRect: &bounds, context: nil, hints: nil) != nil else {
            return nil
        }
        return image
    }
}

/// The menu-bar icon's two motions (A1, E9), as frames swapped in on a timer.
///
/// `MenuBarLabel` draws `frame` when there is one and the state's own glyph otherwise, so the
/// motion is an override that always ends by handing the icon back. `MenuBarMotion` (Core) holds
/// the timings; this draws and swaps. A newer motion cancels an older one mid-way, by
/// generation, so a pause pressed during a shutter blends from wherever the icon is.
@MainActor
final class MenuBarIconMotion: ObservableObject {
    static let shared = MenuBarIconMotion()

    /// What the menu bar shows instead of the state's glyph while a motion runs.
    @Published private(set) var frame: NSImage?
    private var generation = 0
    /// What the icon is showing at rest, so a blend knows where to start.
    private var resting: (icon: MenuIcon, busy: Bool)?
    /// A shutter blink is on screen. A state change during it only moves `resting`: the blink
    /// already ends by blending into whatever the icon is by then.
    private var shuttering = false

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// E9: the state changed; blend the old glyph into the new one over 200 ms.
    func iconChanged(to icon: MenuIcon, busy: Bool) {
        let previous = resting
        resting = (icon, busy)
        guard let previous, previous.icon != icon || previous.busy != busy, !shuttering else { return }
        let from = frame ?? MenuBarGlyph.image(for: previous.icon, busy: previous.busy)
        guard let from, let to = MenuBarGlyph.image(for: icon, busy: busy) else { return }
        run(blending: from, into: to)
    }

    /// A1: Capture now or a delete finished. The lens blinks, a check sits in it for a moment,
    /// and the icon blends back to its state.
    func shutter() {
        generation += 1
        let mine = generation
        let scales = MenuBarMotion.shutterScales(reduceMotion: reduceMotion)
        shuttering = true
        Task { @MainActor [weak self] in
            for scale in scales {
                guard let self, self.generation == mine else { return }
                self.frame = MenuBarGlyph.shutter(dotScale: scale)
                try? await Task.sleep(for: .seconds(MenuBarMotion.shutterInterval))
            }
            guard let self, self.generation == mine else { return }
            guard let check = MenuBarGlyph.check() else {
                self.shuttering = false
                self.frame = nil
                return
            }
            self.frame = check
            try? await Task.sleep(for: .seconds(MenuBarMotion.checkHold))
            guard self.generation == mine else { return }
            guard let resting = self.resting, let to = MenuBarGlyph.image(for: resting.icon, busy: resting.busy)
            else {
                self.shuttering = false
                self.frame = nil
                return
            }
            self.run(blending: check, into: to)
        }
    }

    private func run(blending from: NSImage, into to: NSImage) {
        shuttering = false
        generation += 1
        let mine = generation
        let steps = MenuBarMotion.crossfadeSteps(reduceMotion: reduceMotion)
        Task { @MainActor [weak self] in
            for fraction in steps where fraction < 1 {
                guard let self, self.generation == mine else { return }
                self.frame = MenuBarGlyph.blend(from, into: to, fraction: fraction)
                try? await Task.sleep(for: .seconds(MenuBarMotion.crossfadeInterval))
            }
            guard let self, self.generation == mine else { return }
            self.frame = nil
        }
    }
}

/// The Dock/alert icon for a build that is not in a bundle.
///
/// `swift run Worklens` and `.build/release/Worklens` have no `Info.plist`, so every `NSAlert`
/// and every notification a dev build raises carries the generic executable glyph. The checkout
/// has the rendered `.icns` sitting right there; use it. A bundled app already has its own and
/// is left alone, and a binary copied away from its checkout finds nothing and keeps the
/// placeholder — this is a convenience, never a requirement.
@MainActor
enum DevAppIcon {
    static func applyWhenUnbundled() {
        guard Bundle.main.infoDictionary?["CFBundleIconFile"] == nil else { return }
        guard let url = checkoutIcon(), let image = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = image
    }

    /// `#filePath` is this file inside the checkout, which is the only reliable way back to the
    /// repo root from a binary LaunchServices gave a working directory of `/`. The binary's own
    /// location is tried too, for a `.build` directory that was moved with its checkout.
    private static func checkoutIcon() -> URL? {
        for start in [URL(fileURLWithPath: #filePath), Bundle.main.bundleURL] {
            var directory = start.deletingLastPathComponent()
            for _ in 0..<6 {
                let candidate = directory.appendingPathComponent("Resources/AppIcon.icns")
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
                directory.deleteLastPathComponent()
            }
        }
        return nil
    }
}
