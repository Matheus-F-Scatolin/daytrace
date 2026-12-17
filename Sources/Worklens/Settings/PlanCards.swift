import SwiftUI
import WorklensCore

/// Settings → Usage's plan cards (C1): how full your Claude plan is, window by window, read from
/// the last call (`ClaudePlanReading`), with the tick where Daytrace leaves the rest to you.
///
/// C6: a strip at the top says when Daytrace is leaving the plan to you or the plan is at its
/// limit, in the words Settings → Connections uses, and goes when the window resets. "Live" beats
/// each time a summary lands while the page is open.
struct ClaudePlanCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Re-read every quarter minute, so a window that resets while the page is open turns
        // into its stale sentence, and its strip goes, without waiting for a call.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let strip = PlanMeter.strip(model.summaryRowProblem(.claude))
            PlanCardFrame(
                brand: .claude, title: String(localized: "Your Claude plan", comment: "Usage card"),
                accessory: { LiveBadge(beat: summariesToday) }
            ) {
                if let strip {
                    PlanStatusStrip(strip: strip) { model.openTroubleshooting(strip.help) }
                        .transition(Theme.Motion.transition(
                            .move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion))
                }
                if let meter = PlanMeter.claude(
                    model.claudePlan, thresholdPercent: model.config.subscriptionHeadroomPercent,
                    sayWhy: strip == nil, now: context.date,
                    timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
                ) {
                    ForEach(meter.windows) { window in
                        PlanWindowRow(window: window, threshold: meter.threshold)
                    }
                    Text(meter.footnote)
                        .font(ReaderTheme.Size.chip)
                        .foregroundStyle(ReaderTheme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                } else {
                    Text(PlanMeter.noReading)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: strip)
        }
    }

    /// Screenshots summarized today, every way: what makes "Live" beat.
    private var summariesToday: Int {
        model.summaryUsageToday.values.reduce(0) { $0 + $1.screenshots }
    }
}

/// The plan's status, pinned under the card's title: soft terracotta while Daytrace leaves the
/// plan to you, warn when the plan is at its limit.
private struct PlanStatusStrip: View {
    let strip: PlanMeter.Strip
    let learnMore: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: strip.kind == .limit ? "exclamationmark.triangle" : "info.circle")
                .font(ReaderTheme.Size.rowDetail)
                .accessibilityHidden(true)
            Text(strip.text)
                .font(ReaderTheme.Size.rowDetail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Learn more\u{2026}", comment: "Button"), action: learnMore)
                .buttonStyle(.settingsLink)
                .font(ReaderTheme.Size.rowDetail)
                .fixedSize()
        }
        .foregroundStyle(strip.kind == .limit ? ReaderTheme.warn : ReaderTheme.accentInk)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                .fill(strip.kind == .limit ? ReaderTheme.warn.opacity(0.13) : ReaderTheme.accentSoft)
        )
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

/// "Live", with a dot that sends out one ring each time `beat` goes up. Still under Reduce Motion.
private struct LiveBadge: View {
    let beat: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 as a ring leaves the dot, 1 once it has faded out: at rest there is no ring.
    @State private var phase: CGFloat = 1

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ReaderTheme.ok)
                .frame(width: 7, height: 7)
                .background(
                    Circle()
                        .stroke(ReaderTheme.ok.opacity(0.6 * (1 - phase)), lineWidth: 1.5)
                        .scaleEffect(1 + 2.2 * phase)
                )
            Text(String(localized: "Live", comment: "Usage card: the page updates while open"))
                .font(ReaderTheme.Size.chip)
                .foregroundStyle(ReaderTheme.faint)
        }
        .help(String(localized: "This page updates while it is open.", comment: "Tooltip"))
        .onChange(of: beat) { old, new in
            guard new > old, !reduceMotion else { return }
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { phase = 0 }
            // A ring spreading and fading is its own motion, like the tour's pulse: none of the
            // tokens is a 0.9 s fade-out.
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.9)) { phase = 1 } }
        }
    }
}

/// C7: your ChatGPT plan, plainly. `codex exec` reports no plan windows, so in place of a meter
/// there is a dashed empty track and one sentence saying why; after the plan says it is at its
/// limit, when Daytrace tries again. No percentage and no estimate.
struct CodexPlanCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let limit = PlanMeter.codexLimitLine(
                skips: model.summarySkips, now: context.date,
                timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
            )
            PlanCardFrame(brand: .openAI, title: String(localized: "Your ChatGPT plan", comment: "Usage card")) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(localized: "How full", comment: "Usage card: a plan's fill"))
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.text)
                        Spacer(minLength: 0)
                        Text(String(localized: "Not shared", comment: "Usage card: ChatGPT's fill"))
                            .font(ReaderTheme.Size.control.weight(.medium))
                            .foregroundStyle(ReaderTheme.faint)
                    }
                    Capsule()
                        .strokeBorder(
                            limit == nil ? ReaderTheme.faint : ReaderTheme.warn,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                        .frame(height: 10)
                        .padding(.top, 6)
                        .accessibilityHidden(true)
                    message(limit)
                        .padding(.top, 6)
                        .id(limit == nil)
                        .transition(.opacity)
                }
                .padding(.top, 12)
                .accessibilityElement(children: .combine)
                Text(PlanMeter.usageLine(
                    model.summaryUsageToday[SummaryProvider.codex.rawValue], locale: .autoupdatingCurrent
                ))
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.muted)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .padding(.top, 8)
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: limit)
            .animation(
                Theme.Motion.animation(.number, reduceMotion: reduceMotion),
                value: model.summaryUsageToday[SummaryProvider.codex.rawValue]
            )
        }
    }

    @ViewBuilder private func message(_ limit: String?) -> some View {
        if let limit {
            Label {
                Text(limit)
            } icon: {
                Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            }
            .font(ReaderTheme.Size.small)
            .foregroundStyle(ReaderTheme.warn)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(PlanMeter.codexNotShared)
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The boxed card a plan sits in: its brand mark and name, then whatever it shows.
struct PlanCardFrame<Content: View, Accessory: View>: View {
    /// None for a summarizer Daytrace has no mark for (C3's provider cards).
    let brand: BrandMark?
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        brand: BrandMark?, title: String,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) {
        self.brand = brand
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let brand {
                    Image(nsImage: brand.image)
                        .resizable()
                        .renderingMode(brand.isTemplate ? .template : .original)
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .foregroundStyle(ReaderTheme.ink)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(ReaderTheme.Size.rowTitle.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            content
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).fill(ReaderTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
        .accessibilityElement(children: .contain)
    }
}

extension PlanCardFrame where Accessory == EmptyView {
    init(brand: BrandMark?, title: String, @ViewBuilder content: () -> Content) {
        self.init(brand: brand, title: title, accessory: { EmptyView() }, content: content)
    }
}

/// One window: its name and percentage, the meter with the pause tick, and when it resets. A new
/// reading rolls the figure, slides the fill, and floats the change beside the figure.
private struct PlanWindowRow: View {
    let window: PlanMeter.Window
    let threshold: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var delta: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(window.label)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
                Spacer(minLength: 0)
                if let delta {
                    Text(delta > 0 ? "+\(delta)" : "\(delta)")
                        .font(ReaderTheme.Size.axis.weight(.semibold))
                        .foregroundStyle(ReaderTheme.accentInk)
                        .monospacedDigit()
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 4)),
                            removal: .opacity.combined(with: .offset(y: -6))
                        ))
                        .accessibilityHidden(true)
                }
                Text(window.value)
                    .font(ReaderTheme.Size.control.weight(window.stale ? .medium : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: window.fraction))
            }
            PlanMeterBar(
                fraction: shown ? window.fraction : 0, threshold: threshold,
                stale: window.stale, atThreshold: window.atThreshold
            )
            .padding(.top, 6)
            (Text(window.resetLine).foregroundStyle(ReaderTheme.muted)
                + Text(window.note.map { window.resetLine.isEmpty ? $0 : " \u{00B7} \($0)" } ?? "")
                .foregroundStyle(ReaderTheme.warn))
                .font(ReaderTheme.Size.small)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 17, alignment: .topLeading)
                .padding(.top, 5)
        }
        .padding(.top, 12)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: window)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.label)
        .accessibilityValue([window.value, window.resetLine, window.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .onAppear {
            // The meters fill in once, as the page arrives; under Reduce Motion they are simply there.
            if reduceMotion { shown = true } else { DispatchQueue.main.async { shown = true } }
        }
        .onChange(of: window.fraction) { old, new in
            guard !reduceMotion, !window.stale else { return }
            let change = Int((new * 100).rounded()) - Int((old * 100).rounded())
            guard change != 0 else { return }
            withAnimation(Theme.Motion.lift) { delta = change }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(Theme.Motion.crossfade) { if delta == change { delta = nil } }
            }
        }
    }

    private var valueColor: Color {
        if window.stale { return ReaderTheme.faint }
        return window.atThreshold ? ReaderTheme.warn : ReaderTheme.text
    }
}

/// An 8 pt track: terracotta up to the pause tick, hatched warn past it, and the tick itself. A
/// stale window is an empty dashed outline: its use since the reset is unknown.
struct PlanMeterBar: View {
    let fraction: Double
    let threshold: Double?
    var stale = false
    var atThreshold = false

    private static let height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let cut = threshold ?? 1
            let below = min(fraction, cut)
            let over = max(0, fraction - cut)
            ZStack(alignment: .leading) {
                if stale {
                    Capsule()
                        .strokeBorder(ReaderTheme.faint, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                } else {
                    Capsule().fill(ReaderTheme.line)
                    // One clipped strip, so the fill and the hatch read as one bar with round ends.
                    HStack(spacing: 0) {
                        Rectangle().fill(ReaderTheme.accent)
                            .frame(width: width * below)
                        HatchFill()
                            .frame(width: width * over)
                    }
                    .frame(width: width * (below + over), alignment: .leading)
                    .clipShape(Capsule())
                }
                if let threshold {
                    Capsule()
                        .fill(ReaderTheme.text.opacity(stale ? 0.25 : 0.55))
                        .frame(width: 2, height: Self.height + 8)
                        .offset(x: width * threshold - 1)
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}

/// The part of a window past the pause tick: diagonal warn stripes.
private struct HatchFill: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ReaderTheme.warn.opacity(0.62)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 6
            }
            context.stroke(stripes, with: .color(ReaderTheme.warn), lineWidth: 3)
        }
    }
}
