import AppKit
import SwiftUI
import WorklensCore

/// The one place Daytrace decides what a status looks like and how wide a column is (#109).
///
/// Rules for anything added here:
/// * A token earns its place by having call sites. This file is a vocabulary, not a wish list —
///   it is meant to stay under a screen, or it becomes the smell it was written to remove.
/// * `Layout` and `Typography` are plain `CGFloat`, so the `NSView`-backed hotkey recorder in
///   `PrivacySettingsView` can use the same numbers as the SwiftUI views.
/// * Colours come from `StatusLevel` (WorklensCore) and from the system's semantic colours — no
///   asset catalogue and no hard-coded hex, so light and dark both follow macOS, and the hotkey
///   recorder keeps using `NSColor.controlAccentColor` so it follows the user's chosen accent.
///
/// Documented in `docs/architecture.md`; new UI pulls from here rather than inventing a literal.
enum Theme {
    enum Colors {
        /// The colour of a status, everywhere. See `StatusLevel` for what each case means.
        static func status(_ level: StatusLevel) -> Color {
            switch level {
            case .ok: return .green
            case .attention: return .orange
            case .problem: return .red
            case .neutral: return .primary
            case .muted: return .secondary
            }
        }
    }

    enum Symbols {
        /// The SF Symbol for a status, everywhere. Colour alone is not a status (#133): the
        /// meaning lives on `StatusLevel` in WorklensCore, where it is tested, and this is the
        /// one place the UI asks for it.
        static func status(_ level: StatusLevel) -> String { level.symbolName }
    }

    /// What a piece of text *is*, not what size it is (#237). Every role is a system text style
    /// plus a weight and never a point size, so all of it follows the user's text size for free —
    /// which a hand-set 11-point font never does. `scripts/design-lint.sh` counts the ones left.
    ///
    /// Colour is not part of a `Font`: `sectionHeader` and `metadata` are drawn
    /// `.foregroundStyle(.secondary)` at their call sites, the way they already were.
    enum Text {
        /// The one sentence a window or a banner opens with.
        static let statusTitle: Font = .callout.weight(.semibold)
        /// The text of a row.
        static let rowBody: Font = .callout
        /// The label above a group. Drawn secondary.
        static let sectionHeader: Font = .caption.weight(.semibold)
        /// A time, a count, a filename under a row. Drawn secondary.
        static let metadata: Font = .caption
    }

    /// The two containers, so the material and the corner stop being copy-pasted (#237). Both
    /// take their radius from `Layout.cornerRadius` and their stroke from a system semantic
    /// colour, so light and dark follow macOS with no asset catalogue.
    enum Surface {
        /// The raised block a tile or an empty state sits on.
        struct Card: ViewModifier {
            var padding: CGFloat = Space.section

            func body(content: Content) -> some View {
                content
                    .padding(padding)
                    .background(.background.secondary, in: shape)
                    .overlay(shape.strokeBorder(.separator, lineWidth: 1))
            }
        }

        /// The recessed container a list sits in.
        struct Panel: ViewModifier {
            var padding: CGFloat = Space.row

            func body(content: Content) -> some View {
                content
                    .padding(padding)
                    .background(.quaternary.opacity(0.4), in: shape)
            }
        }

        /// A card or a panel.
        static var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: Layout.cornerRadius, style: .continuous)
        }
    }

    /// The seven named motions (D1, after #237), so no view types its own curve. The values live
    /// in `MotionToken` (WorklensCore), where a test holds them to the rule: springs that barely
    /// overshoot, a press that only shrinks, and a 0.15 s crossfade under Reduce Motion.
    ///
    /// Pick by what is happening, not by how it should feel: `hover` for a tint, `press` for a
    /// held control, `select` for a highlight moving, `layout` for a disclosure, `lift` for a
    /// toast, `number` for a figure, `entrance` for a page. Under Reduce Motion a call site keeps
    /// its colour and opacity changes (they crossfade) and drops its scale, offset and slide.
    /// TourOverlay's `draw` and `pulse` are the named exceptions.
    enum Motion {
        static let hover = animation(.hover)
        static let press = animation(.press)
        static let select = animation(.select)
        static let layout = animation(.layout)
        static let lift = animation(.lift)
        static let number = animation(.number)
        static let entrance = animation(.entrance)
        /// Every motion under Reduce Motion, and a plain dim or fade any time.
        static let crossfade: Animation = .easeInOut(duration: MotionToken.reducedDuration)

        /// The older names, kept for their call sites: a state settling, something appearing.
        static var quick: Animation { hover }
        static var reveal: Animation { layout }

        /// The token as SwiftUI runs it.
        static func animation(_ token: MotionToken) -> Animation {
            switch token.curve {
            case let .easeOut(duration):
                return .easeOut(duration: duration)
            case let .spring(response, damping):
                return .spring(response: response, dampingFraction: damping)
            }
        }

        /// A spring token as a `Spring`, for keyframes. An ease comes back as the default spring.
        static func spring(_ token: MotionToken) -> Spring {
            guard case let .spring(response, damping) = token.curve else { return Spring() }
            return Spring(response: response, dampingRatio: damping)
        }

        /// The token, or the crossfade under Reduce Motion. For colour and opacity; a scale or an
        /// offset the call site has to leave at rest itself when `reduceMotion` is true.
        static func animation(_ token: MotionToken, reduceMotion: Bool) -> Animation {
            reduceMotion ? crossfade : animation(token)
        }

        /// `nil` under Reduce Motion, which is how SwiftUI is told to change the value with no
        /// animation at all: for a turn or a scroll, which no crossfade can stand in for.
        static func animation(reduceMotion: Bool, _ animation: Animation = quick) -> Animation? {
            reduceMotion ? nil : animation
        }

        /// A transition that becomes a plain fade under Reduce Motion.
        static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition {
            reduceMotion ? .opacity : transition
        }

        /// For a change made away from any view (the model swapping what the reader shows), which
        /// has no `\.accessibilityReduceMotion` to read: asks the system instead.
        @MainActor
        static func run<Result>(_ token: MotionToken, _ body: () throws -> Result) rethrows -> Result {
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            return try withAnimation(animation(token, reduceMotion: reduce), body)
        }

        /// A hover wash fading in (pointer arriving) or out (D3): 100 ms in, 180 ms out, or the
        /// crossfade under Reduce Motion.
        static func wash(entering: Bool, reduceMotion: Bool) -> Animation {
            reduceMotion ? crossfade : .easeOut(duration: MotionToken.washDuration(entering: entering))
        }

        /// A status pill's fill and words changing (F6): a 220 ms crossfade, or the shorter one
        /// under Reduce Motion.
        static func status(reduceMotion: Bool) -> Animation {
            reduceMotion ? crossfade : .easeInOut(duration: MotionToken.statusCrossfade)
        }

        /// How far a held control shrinks, or 1 under Reduce Motion.
        static func pressScale(_ pressed: Bool, reduceMotion: Bool, to scale: Double = MotionToken.pressScale) -> CGFloat {
            pressed && !reduceMotion ? CGFloat(scale) : 1
        }
    }

    /// Gaps. `row` inside a row, `section` between the blocks of a tab, `pane` around a tab.
    enum Space {
        static let row: CGFloat = 6
        static let section: CGFloat = 14
        static let pane: CGFloat = 20
    }

    enum Layout {
        /// A text field or control sitting in a row. A base size: a view that keeps a width
        /// wraps it in `@ScaledMetric` so it grows with the user's text size (#133).
        static let field: CGFloat = 240
        /// The narrow gutter left where a column of timestamps or layer names still has to line
        /// up — Activity's clock, the provenance file list. Also `@ScaledMetric`'s base.
        static let labelColumnNarrow: CGFloat = 130
        /// A panel or a grouped list.
        static let cornerRadius: CGFloat = 8
    }

    /// The Settings window itself (#133). It is resizable now — `.windowResizability(
    /// .contentMinSize)` on the `Settings` scene — so these are a floor and a first guess, not
    /// a pin. The minimum is wider than the 580 pt the old fixed window used because the
    /// sidebar takes its share before the content sees any of it.
    enum SettingsWindow {
        /// Fixed, not a min/ideal/max: the sidebar is a plain `List` in an `HStack` now, with no
        /// split view to drag its divider. See `SettingsView.sidebar`.
        static let sidebarWidth: CGFloat = 190
        static let minWidth: CGFloat = 720
        static let idealWidth: CGFloat = 780
        static let minHeight: CGFloat = 560
        static let idealHeight: CGFloat = 640
    }

    /// The reader window (#134). Wider than Settings because the Weeks grid is seven columns wide.
    /// The ideal size is also the scene's `defaultSize`, the size a first launch opens at: without
    /// it a fresh Mac opened the window at its minimum, too small for Today's chart and the tour.
    /// It is the size `render-demo` draws the README screenshots at, and macOS shrinks it to fit
    /// a smaller screen.
    enum ReaderWindow {
        static let minWidth: CGFloat = 760
        static let idealWidth: CGFloat = 1140
        static let minHeight: CGFloat = 520
        static let idealHeight: CGFloat = 750
        /// How wide a centred sentence on a status card is allowed to get before it stops being
        /// readable.
        static let cardWidth: CGFloat = 380
        /// The update toast once What changed has unfolded it: one line, however long the title.
        static let toastWidth: CGFloat = 560
    }

    /// Today detail A: one Today bar read in full. About the prototype's 640 by 616, and never
    /// so small the strip and three moments stop fitting.
    enum DetailWindow {
        static let minWidth: CGFloat = 480
        static let idealWidth: CGFloat = 640
        static let minHeight: CGFloat = 420
        static let idealHeight: CGFloat = 616
    }

    /// The welcome window (#131). Narrower than the reader — it is one column of prose and a
    /// handful of controls — and tall enough that page 1's four lists do not need scrolling on
    /// a laptop screen.
    enum SetupWindow {
        static let minWidth: CGFloat = 620
        static let idealWidth: CGFloat = 660
        static let minHeight: CGFloat = 520
        static let idealHeight: CGFloat = 640
    }

    enum Typography {
        /// Point size for AppKit text drawn inside a control. SwiftUI uses `.caption` and friends;
        /// only the hand-drawn recorder needs a number, and since #154 it takes
        /// `NSFont.systemFontSize` so it tracks the system text size rather than a hard 12.
        /// Named `Typography` rather than `Type` because `Theme.Type` already means Theme's own
        /// metatype.
        static var controlPointSize: CGFloat { NSFont.systemFontSize }
    }
}

/// `Theme.Surface` as the two modifiers everything actually calls.
extension View {
    /// The raised block a tile or an empty state sits on.
    func card(padding: CGFloat = Theme.Space.section) -> some View {
        modifier(Theme.Surface.Card(padding: padding))
    }

    /// The recessed container a list sits in.
    func panel(padding: CGFloat = Theme.Space.row) -> some View {
        modifier(Theme.Surface.Panel(padding: padding))
    }
}

/// D3: one highlight per group that glides to the chosen item instead of each item painting its
/// own fill. Put it on the highlight shape drawn behind the selected item only, and drive the move
/// with `.animation(Theme.Motion.animation(.select, reduceMotion:), value: selection)` on the
/// group's container. Under Reduce Motion the highlights are not matched, so the old one fades out
/// where it was and the new one fades in where it lands: a crossfade, no slide.
extension View {
    @ViewBuilder
    func slidingSelection(_ id: some Hashable, in namespace: Namespace.ID, reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            matchedGeometryEffect(id: id, in: namespace)
        }
    }
}
