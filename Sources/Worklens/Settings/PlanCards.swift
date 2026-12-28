import AppKit
import SwiftUI
import WorklensCore

/// Settings → Usage's plan cards (C1): how full your Claude plan is, window by window, read from
/// the last call (`ClaudePlanReading`), with the tick where Daytrace leaves the rest to you.
///
/// C6: a strip at the top says when Daytrace is leaving the plan to you or the plan is at its
/// limit, in the words Settings → Connections uses, and goes when the window resets. "Live" beats
/// each time a summary lands while the page is open.
///
/// C5: a handle above the windows sets how much of either window Daytrace uses. Dragging moves
/// the tick and the hatched "left for you" zone on both windows at once; the value is saved on
/// release only, since a save rebuilds the summarizers.
struct ClaudePlanCard: View {
    @ObservedObject var model: AppModel
    let range: UsageSummary.Range
    /// UX 59: whether the windows fill in: the first visit to Usage only.
    let opens: Bool
    @State private var raised = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The handle's stop while it is held, and after it is let go until the saved value comes
    /// back from the reload. Dropping it at once showed the old value for the length of the
    /// reload, so the knob sprang back to it and then forward again.
    @State private var draft: Int?
    /// The stop last written to the file, until the reload brings it back. The loaded config
    /// trails a save by a moment, so comparing a release with it alone missed a quick drag back:
    /// 80 → 70 saved 70, and a release on 80 before the reload looked like no change.
    @State private var written: Int?

    private static let headroomKey = "SUBSCRIPTION_HEADROOM_PERCENT"
    private var threshold: Int { draft ?? model.config.subscriptionHeadroomPercent }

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
                    model.claudePlan, thresholdPercent: threshold,
                    sayWhy: strip == nil, now: context.date,
                    timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
                ) {
                    PlanThresholdScale(
                        value: threshold, enabled: !model.isSettingLocked(Self.headroomKey),
                        onChange: { draft = $0 }, onCommit: commit
                    )
                    .padding(.top, 14)
                    ForEach(meter.windows) { window in
                        PlanWindowRow(window: window, threshold: meter.threshold, opens: opens)
                    }
                    Text(PlanThreshold.caption(threshold, locale: .autoupdatingCurrent))
                        .font(ReaderTheme.Size.small)
                        .foregroundStyle(ReaderTheme.muted)
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(threshold)))
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: threshold)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                    if let note = model.settingNote(Self.headroomKey) {
                        Text(note.text)
                            .font(ReaderTheme.Size.small)
                            .foregroundStyle(note.tone == .attention ? ReaderTheme.warn : ReaderTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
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
                ServiceLineView(model: model, provider: SummaryProvider.claude.rawValue, range: range, raised: $raised)
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: strip)
        }
        .zIndex(raised ? 1 : 0)
        // The reload that follows a save lands a moment later; the held stop gives way only then.
        .onChange(of: model.config.subscriptionHeadroomPercent) { _, saved in
            if draft == saved { draft = nil }
            if written == saved { written = nil }
        }
    }

    /// How long a saved stop is held if no reload brings it back as a change (a refused reload,
    /// or a drag back to the value already loaded).
    private static let draftHold: Duration = .seconds(5)

    /// Saves the handle's stop, once, as it is let go: the save rebuilds the summarizers, which
    /// is why nothing is written while it is still moving. Says "Saved" like every Settings change.
    /// The stop stays drawn until the reload brings the saved value back.
    private func commit(_ value: Int) {
        // What the file holds now: the last stop written if its reload has not landed yet.
        guard value != (written ?? model.config.subscriptionHeadroomPercent) else {
            if written == nil { draft = nil }
            return
        }
        draft = value
        guard model.saveSetting(Self.headroomKey, String(value), as: nil) else {
            draft = nil
            return
        }
        written = value
        // A reload that brings back the value already loaded changes nothing, so the held stop
        // and the record also give way after a while on their own.
        Task { @MainActor in
            try? await Task.sleep(for: Self.draftHold)
            if draft == value { draft = nil }
            if written == value { written = nil }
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
            ControlsRow(alignment: .firstTextBaseline, spacing: 8, minimumText: 180) {
                Text(strip.text)
                    .font(ReaderTheme.Size.rowDetail)
                    .fixedSize(horizontal: false, vertical: true)
            } controls: {
                Button(String(localized: "Learn more\u{2026}", comment: "Button"), action: learnMore)
                    .buttonStyle(.settingsLink)
                    .font(ReaderTheme.Size.rowDetail)
            }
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

/// C7, UX 39: your ChatGPT plan. `codex exec` reports no plan windows, so there is no meter; an
/// info mark by the title says why, and after the plan says it is at its limit, a line says when
/// Daytrace tries again. No percentage and no estimate.
struct CodexPlanCard: View {
    @ObservedObject var model: AppModel
    let range: UsageSummary.Range
    @State private var raised = false
    @State private var explaining = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let limit = PlanMeter.codexLimitLine(
                skips: model.summarySkips, now: context.date,
                timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
            )
            PlanCardFrame(
                brand: .openAI, title: String(localized: "Your ChatGPT plan", comment: "Usage card"),
                accessory: { notShared }
            ) {
                if let limit {
                    Label {
                        Text(limit)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    }
                    .font(ReaderTheme.Size.small)
                    .foregroundStyle(ReaderTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .transition(.opacity)
                }
                ServiceLineView(model: model, provider: SummaryProvider.codex.rawValue, range: range, raised: $raised)
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: limit)
        }
        .zIndex(raised || explaining ? 1 : 0)
    }

    private var notShared: some View {
        Image(systemName: "info.circle")
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.faint)
            .contentShape(Rectangle())
            .onHover { explaining = $0 }
            .overlay(alignment: .topTrailing) {
                if explaining {
                    ReaderTooltip(title: PlanMeter.codexNotShared, value: "")
                        .fixedSize()
                        .alignmentGuide(.top) { _ in -22 }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: explaining)
            .accessibilityElement()
            .accessibilityLabel(PlanMeter.codexNotShared)
    }
}

/// The boxed card a plan sits in: its brand mark and name, then whatever it shows.
struct PlanCardFrame<Content: View, Accessory: View>: View {
    /// None for a summarizer Daytrace has no mark for.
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
                        .foregroundStyle(ReaderTheme.text)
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
    @State private var shown: Bool
    @State private var delta: Int?

    init(window: PlanMeter.Window, threshold: Double?, opens: Bool) {
        self.window = window
        self.threshold = threshold
        _shown = State(initialValue: !opens)
    }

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
            // C5: the tick and the zone follow the handle with a small bounce; still under
            // Reduce Motion, where they move at once.
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: threshold)
            .padding(.top, 8)
            (Text(window.resetLine).foregroundStyle(ReaderTheme.muted)
                + Text(window.note.map { window.resetLine.isEmpty ? $0 : " \u{00B7} \($0)" } ?? "")
                .foregroundStyle(ReaderTheme.warn))
                .font(ReaderTheme.Size.small)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 17, alignment: .topLeading)
                .padding(.top, 6)
        }
        .padding(.top, 14)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: window)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.label)
        .accessibilityValue([window.value, window.resetLine, window.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .onAppear {
            // The meters fill in on the first visit (UX 59); under Reduce Motion they are simply there.
            guard !shown else { return }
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
///
/// The tick is an overlay: inside the track's stack, any height of its own would set the stack's
/// height, and the capsules would stretch to it.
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
                        .strokeBorder(ReaderTheme.faint, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else {
                    Capsule().fill(ReaderTheme.line)
                    // C5: past the tick, faint stripes: the share left for your own work.
                    if let threshold {
                        ZoneHatch()
                            .frame(width: width * (1 - threshold))
                            .offset(x: width * threshold)
                    }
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
            }
            .frame(width: width, height: Self.height, alignment: .leading)
            // The track's own round end clips the stripes past the tick.
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                // The tick spans the track's height and no more.
                if let threshold {
                    Rectangle()
                        .fill(ReaderTheme.text.opacity(stale ? 0.25 : 0.55))
                        .frame(width: 2, height: Self.height)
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
            // The stripes start a height before the left edge to meet it at a slant; keep them
            // inside, or they run over the fill and the tick beside this strip.
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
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

/// The share of a window past the pause tick, left for your own work (C5): faint diagonal stripes
/// on the track, under any fill.
private struct ZoneHatch: View {
    var body: some View {
        Canvas { context, size in
            // The stripes start a height before the left edge to meet it at a slant; keep them
            // inside, or they run over the fill and the tick beside this strip.
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(stripes, with: .color(ReaderTheme.muted.opacity(0.3)), lineWidth: 2)
        }
    }
}

/// C5: the handle above the plan's windows. It snaps through `PlanThreshold.stops` with a tick
/// of the trackpad and a small bounce, follows the pointer while held, and hands its stop to
/// `onCommit` only when let go. UX 60: only the knob drags, from where you took hold of it; a
/// press on a stop glides there, and a press anywhere else does nothing. The arrow keys, Home and End move it a stop at a time and save
/// at once, and VoiceOver adjusts it like a slider.
private struct PlanThresholdScale: View {
    /// The stop shown: the held one while dragging, else the saved one.
    let value: Int
    let enabled: Bool
    let onChange: (Int) -> Void
    let onCommit: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the pointer holds the knob, 0…100 along the meter, while dragging.
    @State private var held: Double?
    /// The stop the drag began on, to save only a change.
    @State private var start: Int?
    /// The stop the knob last snapped to during this drag.
    @State private var snapped: Int?
    /// What this press turned out to be, decided once, where it landed.
    @State private var press: PlanThreshold.Press?
    /// Down while the button is: a drag the system takes away ends here without `onEnded`.
    @GestureState private var pressing = false
    @State private var overKnob = false
    @FocusState private var focused: Bool

    /// Room for the label above the knob, the knob on the rail, and the stop numbers under it.
    private static let labelHeight: CGFloat = 24
    private static let knob = CGFloat(PlanThreshold.knobRadius * 2)
    private static let height: CGFloat = labelHeight + knob + 16

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let at = held ?? Double(value)
            let knobX = PlanThreshold.position(at, width: width)
            let railY = Self.labelHeight + Self.knob / 2 - 1
            ZStack(alignment: .topLeading) {
                // The rail: faint where the handle cannot go, darker across its stops.
                Capsule().fill(ReaderTheme.line)
                    .frame(width: width, height: 2)
                    .offset(y: railY)
                Capsule().fill(ReaderTheme.bar)
                    .frame(width: width * 0.5, height: 2)
                    .offset(x: width * 0.5, y: railY)
                ForEach(PlanThreshold.stops, id: \.self) { stop in
                    let x = PlanThreshold.position(Double(stop), width: width)
                    Capsule().fill(ReaderTheme.bar)
                        .frame(width: 2, height: 10)
                        .offset(x: x - 1, y: Self.labelHeight + 3)
                    Text(verbatim: Format.count(stop, locale: .autoupdatingCurrent))
                        .font(ReaderTheme.Size.axis.weight(stop == value ? .semibold : .regular))
                        .foregroundStyle(stop == value ? ReaderTheme.text : ReaderTheme.faint)
                        .monospacedDigit()
                        .fixedSize()
                        .alignmentGuide(.leading) { d in -PlanThreshold.labelStart(center: x, labelWidth: d.width, width: width) }
                        .offset(y: Self.labelHeight + Self.knob)
                }
                Text(PlanThreshold.handleLabel(value, locale: .autoupdatingCurrent))
                    // The words swap in place, so they never drift out of the pill as it moves.
                    .contentTransition(.identity)
                    .font(ReaderTheme.Size.chip.weight(.semibold))
                    .foregroundStyle(ReaderTheme.canvas)
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip).fill(enabled ? ReaderTheme.text : ReaderTheme.faint))
                    .fixedSize()
                    // Centred over the knob, and kept inside the track at its end.
                    .alignmentGuide(.leading) { d in -PlanThreshold.labelStart(center: knobX, labelWidth: d.width, width: width) }
                Circle()
                    .fill(ReaderTheme.surface)
                    .overlay(Circle().strokeBorder(enabled ? ReaderTheme.accent : ReaderTheme.faint, lineWidth: 2))
                    .background(Circle().stroke(ReaderTheme.accentSoft, lineWidth: focused ? 6 : 0))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(knobScale)
                    .offset(x: knobX - Self.knob / 2, y: Self.labelHeight)
            }
            // Under the pointer the knob follows it exactly; let go, or moved by a key, it springs
            // to its stop. Nothing moves under Reduce Motion.
            .animation(held == nil ? Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select) : nil, value: at)
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.press), value: knobScale)
            .frame(width: width, height: Self.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard enabled, case let .active(point) = phase else { return overKnob = false }
                overKnob = PlanThreshold.holdsKnob(
                    x: point.x, y: point.y, width: width, value: value, knobY: Self.knobY)
            }
            .thresholdCursor(over: overKnob || held != nil, holding: held != nil)
            .gesture(drag(width: width), including: enabled ? .all : .none)
            .onChange(of: pressing) { _, down in
                // A turn later, so a press that was let go has already been through `onEnded`.
                if !down { DispatchQueue.main.async { if !pressing { abandon() } } }
            }
        }
        .frame(height: Self.height)
        .focusable(enabled)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            let next: Int
            switch press.key {
            case .leftArrow, .downArrow: next = PlanThreshold.step(from: value, by: -1)
            case .rightArrow, .upArrow: next = PlanThreshold.step(from: value, by: 1)
            case .home: next = PlanThreshold.stops.first ?? value
            default: next = PlanThreshold.stops.last ?? value
            }
            move(to: next, save: true)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Use a Claude plan up to", comment: "Setting"))
        .accessibilityValue(Format.percent(value, locale: .autoupdatingCurrent))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(to: PlanThreshold.step(from: value, by: 1), save: true)
            case .decrement: move(to: PlanThreshold.step(from: value, by: -1), save: true)
            @unknown default: break
            }
        }
    }

    private static let knobY = Double(labelHeight + knob / 2)

    /// Held, the knob grows a little.
    private var knobScale: CGFloat { !reduceMotion && held != nil ? 1.2 : 1 }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, down, _ in down = true }
            .onChanged { gesture in
                if press == nil { begin(at: gesture.startLocation, width: width) }
                guard case let .grab(offset) = press else { return }
                guard let percent = PlanThreshold.held(
                    x: gesture.location.x, offset: offset, width: width,
                    moved: snapped != nil || gesture.translation.width != 0) else { return }
                held = percent
                let stop = PlanThreshold.snap(percent)
                if stop != (snapped ?? value) {
                    snapped = stop
                    move(to: stop, save: false)
                }
            }
            .onEnded { _ in
                defer { press = nil }
                guard case .grab = press else { return }
                let stop = snapped ?? start ?? value
                start = nil
                snapped = nil
                held = nil
                // The card saves only a change, and lets go of the held stop either way.
                onCommit(stop)
            }
    }

    /// The press ended without being let go: back to the stop it began on, with nothing saved.
    private func abandon() {
        guard press != nil else { return }
        press = nil
        guard let from = start else { return }
        start = nil
        snapped = nil
        held = nil
        onCommit(from)
    }

    private func begin(at point: CGPoint, width: CGFloat) {
        let landed = PlanThreshold.press(
            x: point.x, y: point.y, width: width, value: value,
            knobY: Self.knobY, stopsY: Double(Self.labelHeight))
        press = landed
        switch landed {
        case .grab:
            focused = true
            start = value
            held = Double(value)
        case let .go(stop):
            focused = true
            move(to: stop, save: true)
        case .nothing:
            break
        }
    }

    /// To a new stop: a tick of the trackpad, then the meters follow. Saved at once from the
    /// keyboard or a press on a stop; from a drag, only when it lets go.
    private func move(to stop: Int, save: Bool) {
        guard stop != value || save else { return }
        if stop != value {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            onChange(stop)
        }
        if save { onCommit(stop) }
    }
}

extension View {
    /// The open hand over the knob, closed while it is held (macOS 15 and later).
    @ViewBuilder
    fileprivate func thresholdCursor(over: Bool, holding: Bool) -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(over ? (holding ? .grabActive : .grabIdle) : nil)
        } else {
            self
        }
    }
}
