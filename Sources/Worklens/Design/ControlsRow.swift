import SwiftUI
import WorklensCore

/// Wrapping text on the left and its controls on the right, or the controls on their own line
/// under the text when beside it they would leave it too narrow to read (`RowFit`). Controls too
/// wide for one line go on to the next.
///
/// Use it for any row that pairs text that can wrap with a pill, link or button. In a plain
/// `HStack` the controls take their full width first and the text wraps in whatever remains,
/// down to a few letters a line. It is one layout and not a `ViewThatFits`, so the controls keep
/// their identity, hover and focus when they move.
///
/// Where something comes before the text (a glyph), mark the text with `controlsRowText()`, and
/// controls under it line up with the text.
struct ControlsRow<Label: View, Controls: View>: View {
    var alignment: VerticalAlignment = .center
    /// Between the text and the controls.
    var spacing: CGFloat = 20
    var controlSpacing: CGFloat = 10
    var minimumText: CGFloat = RowFit.readableText
    @ViewBuilder var label: Label
    @ViewBuilder var controls: Controls

    var body: some View {
        ControlsRowLayout(alignment: alignment, spacing: spacing, minimumText: minimumText) {
            // Each side is one subview whatever is in it, including nothing.
            HStack(alignment: alignment, spacing: 0) { label }
            ControlsFlow(alignment: alignment, spacing: controlSpacing) { controls }
        }
    }
}

extension View {
    /// Where a `ControlsRow`'s text starts, past any glyph.
    func controlsRowText() -> some View {
        alignmentGuide(.controlsRowText) { $0[.leading] }
    }
}

private extension HorizontalAlignment {
    enum ControlsRowText: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.leading] }
    }

    static let controlsRowText = HorizontalAlignment(ControlsRowText.self)
}

private struct ControlsRowLayout: Layout {
    let alignment: VerticalAlignment
    let spacing: CGFloat
    let minimumText: CGFloat
    /// Between the text and the controls under it.
    private let lineSpacing: CGFloat = 8

    private struct Arrangement {
        var size: CGSize
        var label: CGPoint
        var labelWidth: CGFloat?
        var controls: CGPoint
        /// nil keeps them on one line at their own width.
        var controlsWidth: CGFloat?
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = arrange(bounds.width, subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.minX + plan.label.x, y: bounds.minY + plan.label.y),
            proposal: ProposedViewSize(width: plan.labelWidth, height: nil)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + plan.controls.x, y: bounds.minY + plan.controls.y),
            proposal: ProposedViewSize(width: plan.controlsWidth, height: nil)
        )
    }

    /// The text's baseline, so a glyph beside the whole row can line up with its first line.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
        subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard guide == .firstTextBaseline else { return nil }
        let plan = arrange(bounds.width, subviews)
        let label = subviews[0].dimensions(in: ProposedViewSize(width: plan.labelWidth, height: nil))
        return plan.label.y + label[guide]
    }

    private func arrange(_ width: CGFloat?, _ subviews: Subviews) -> Arrangement {
        let ideal = subviews[0].dimensions(in: .unspecified)
        let controls = subviews[1].dimensions(in: .unspecified)
        let gap = controls.width > 0 ? spacing : 0
        // As wide as it is offered, as a row with a `Spacer` is.
        let room = width ?? ideal.width + gap + controls.width
        let inset = ideal[.controlsRowText]
        let beside = RowFit.sitsBeside(
            room: Double(room), inset: Double(inset), text: Double(ideal.width - inset),
            controls: Double(controls.width), spacing: Double(gap), minimum: Double(minimumText)
        )
        guard beside else {
            let label = subviews[0].dimensions(in: ProposedViewSize(width: room, height: nil))
            let under = subviews[1].dimensions(in: ProposedViewSize(width: max(0, room - inset), height: nil))
            return Arrangement(
                size: CGSize(width: room, height: label.height + lineSpacing + under.height),
                label: .zero, labelWidth: room,
                controls: CGPoint(x: inset, y: label.height + lineSpacing),
                controlsWidth: max(0, room - inset)
            )
        }
        let labelWidth = max(0, room - gap - controls.width)
        let label = subviews[0].dimensions(in: ProposedViewSize(width: labelWidth, height: nil))
        // Both sides hang from one line: their centres, or their first baselines.
        let line = max(label[alignment], controls[alignment])
        let labelY = line - label[alignment]
        let controlsY = line - controls[alignment]
        return Arrangement(
            size: CGSize(width: room, height: max(labelY + label.height, controlsY + controls.height)),
            label: CGPoint(x: 0, y: labelY), labelWidth: labelWidth,
            controls: CGPoint(x: room - controls.width, y: controlsY)
        )
    }
}

/// Controls in a line at their own widths, going on to the next line where the width runs out.
/// `ControlsRow` lays its controls out in one; use another where they need a modifier as a group.
struct ControlsFlow: Layout {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 10
    private let lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        flow(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The proposal and not the bounds: rounding must not send the last control down a line.
        let width = proposal.width ?? .infinity
        for (view, place) in zip(subviews, flow(width, subviews).places) {
            view.place(
                at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: offer(width, to: view)
            )
        }
    }

    /// Its own width, or the whole line for one that is wider than that, such as a flow in a flow.
    private func offer(_ width: CGFloat, to view: LayoutSubview) -> ProposedViewSize {
        view.sizeThatFits(.unspecified).width > width + 0.5 ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func flow(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, places: [CGPoint]) {
        let sizes = subviews.map { $0.dimensions(in: offer(width, to: $0)) }
        var places = [CGPoint](repeating: .zero, count: sizes.count)
        var widest: CGFloat = 0
        var top: CGFloat = 0
        var start = 0
        while start < sizes.count {
            var end = start
            var x: CGFloat = 0
            while end < sizes.count {
                let next = (end == start ? 0 : x + spacing) + sizes[end].width
                if end > start, next > width + 0.5 { break }
                places[end].x = next - sizes[end].width
                x = next
                end += 1
            }
            let line = sizes[start..<end]
            let guide = line.map { $0[alignment] }.max() ?? 0
            let below = line.map { $0.height - $0[alignment] }.max() ?? 0
            for index in start..<end { places[index].y = top + guide - sizes[index][alignment] }
            widest = max(widest, x)
            top += guide + below + lineSpacing
            start = end
        }
        return (CGSize(width: widest, height: max(0, top - lineSpacing)), places)
    }
}
