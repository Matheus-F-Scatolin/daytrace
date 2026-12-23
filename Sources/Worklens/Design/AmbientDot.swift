import AppKit
import QuartzCore
import SwiftUI

/// A small filled dot whose endless motion runs in the window server instead of in SwiftUI.
///
/// A `repeatForever` or `phaseAnimator` on a dot re-evaluates and re-lays out its whole window on
/// every frame, on the main thread, for as long as the dot is on screen, and goes on while the
/// window is behind another one. A Core Animation layer is handed over once and costs this
/// process nothing after that. The curves are the same cubics SwiftUI's `.easeInOut` and
/// `.easeOut` use, so the dot looks as it did.
struct AmbientDot: NSViewRepresentable {
    enum Motion: Equatable {
        /// Opacity from 1 down to `low` and back, `half` seconds each way.
        case breath(low: Double, half: Double)
        /// Grows from its own size to `scale` while fading from `from` to nothing, then again.
        case ripple(scale: Double, from: Double, duration: Double)
    }

    let color: Color
    let size: CGFloat
    let motion: Motion

    func makeNSView(context: Context) -> AmbientDotView {
        AmbientDotView(color: NSColor(color), motion: motion)
    }

    func updateNSView(_ view: AmbientDotView, context: Context) {
        view.update(color: NSColor(color), motion: motion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AmbientDotView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class AmbientDotView: NSView {
    private let dot = CALayer()
    private var color: NSColor
    private var motion: AmbientDot.Motion
    private static let key = "ambient"

    init(color: NSColor, motion: AmbientDot.Motion) {
        self.color = color
        self.motion = motion
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        dot.actions = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull(), "backgroundColor": NSNull()]
        layer?.addSublayer(dot)
        paint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    func update(color: NSColor, motion: AmbientDot.Motion) {
        if color != self.color {
            self.color = color
            paint()
        }
        if motion != self.motion {
            self.motion = motion
            run()
        }
    }

    override func layout() {
        super.layout()
        dot.bounds = CGRect(origin: .zero, size: bounds.size)
        dot.position = CGPoint(x: bounds.midX, y: bounds.midY)
        dot.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    /// A layer loses its animations when it leaves a window, so they start again on the way in.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dot.contentsScale = window?.backingScaleFactor ?? 2
        run()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.backgroundColor = color.cgColor
        }
    }

    private func run() {
        dot.removeAnimation(forKey: Self.key)
        guard window != nil else { return }
        dot.add(Self.animation(for: motion), forKey: Self.key)
    }

    static func animation(for motion: AmbientDot.Motion) -> CAAnimation {
        let result: CAAnimation
        switch motion {
        case let .breath(low, half):
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = low
            fade.duration = half
            fade.autoreverses = true
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            result = fade
        case let .ripple(scale, from, duration):
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = scale
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = 0
            let both = CAAnimationGroup()
            both.animations = [grow, fade]
            both.duration = duration
            both.timingFunction = CAMediaTimingFunction(name: .easeOut)
            result = both
        }
        result.repeatCount = .infinity
        result.isRemovedOnCompletion = false
        return result
    }
}
