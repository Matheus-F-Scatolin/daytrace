import AppKit
import SwiftUI
import WorklensCore

/// Settings → Usage (#286): what today has cost against the budget, the last 30 days, and the
/// disk.
///
/// From the old window: the Models & budget pane minus the keys (Connections) and the read-only
/// model and price rows (Advanced), and General's data rows. The 30-day table is a bar
/// chart now; "Copy as CSV" copies its columns.
struct UsageSection: View {
    @ObservedObject var model: AppModel
    @State private var budgetText = ""
    /// What went wrong the last time Change… picked a folder, under the Data folder row (A11).
    @State private var folderProblem: String?
    @FocusState private var budgetFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How often the open page re-reads today's summaries and the plan (C6).
    private static let refreshInterval: Duration = .seconds(10)

    private var spent: Double { model.state.counts.spendUSD }
    private var budget: Double { model.state.budgetUSD }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            plans
            hero
            if UsageSummary.showsBudget(order: order, spent: spent) {
                gemini
            }
            ProviderCards(model: model)
            SpendChart(model: model)
            storage
        }
        .onAppear { budgetText = Self.amount(model.config.dailyBudgetUSD) }
        .onChange(of: model.config.dailyBudgetUSD) { _, value in
            if !budgetFocused { budgetText = Self.amount(value) }
        }
        .task {
            await model.refreshCounters()
            await model.refreshScreenshotBytes()
            // C6: live while the page is open. The ledger has no publisher, so the page asks again
            // on its own cadence, and stops when it closes.
            while !Task.isCancelled {
                await model.refreshSpendHistory()
                model.reloadClaudePlan()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }

    private var order: [SummaryProvider] { SummaryProviders.effective(model.config) }

    /// C2: the budget is Gemini's alone, so it sits under Gemini's name, says what really happens
    /// once it is spent, and — with a plan leading the hero — what Gemini spent today.
    private var gemini: some View {
        let heroIsScreenshots = UsageSummary.hero(
            order: order, usage: model.summaryUsageToday, spent: spent, budget: budget
        ).isScreenshots
        return SettingsGroup(String(localized: "Gemini API key", comment: "Settings group")) {
            budgetRow
            if heroIsScreenshots {
                SettingsRow(String(localized: "Spent today", comment: "Setting")) {
                    SettingsValueText(Format.money(spent, locale: .autoupdatingCurrent))
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: spent))
                        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: spent)
                }
            }
            // With a plan in the order only Gemini waits; summarizing carries on.
            if !UsageSummary.hasPlan(order), model.menu.spendLevel == .over,
               let target = model.menu.budgetRaiseTarget {
                    SettingsRow(
                        String(localized: "Summarizing is on hold for today", comment: "Setting"),
                        detail: String(localized: "Screenshots are kept on hold until the budget allows them.", comment: "Setting detail")
                    ) {
                        Button(L10n.format("Raise to %@ and resume", Format.money(target, locale: .autoupdatingCurrent))) {
                            model.raiseBudgetToday(to: target)
                            model.settingsSaved(String(localized: "Daily budget", comment: "Setting"))
                        }
                        .buttonStyle(.settingsPrimary)
                    }
                }
        }
    }

    // MARK: Plans

    /// C1, C7: how full each plan in the order is, first, since on a plan the dollars below are $0.
    /// ChatGPT's card says plainly that its fill is not shared.
    @ViewBuilder private var plans: some View {
        let order = SummaryProviders.effective(model.config)
        if order.contains(.claude) || order.contains(.codex) {
            VStack(alignment: .leading, spacing: 8) {
                if order.contains(.claude) { ClaudePlanCard(model: model) }
                if order.contains(.codex) { CodexPlanCard(model: model) }
            }
        }
    }

    // MARK: Today

    /// C2: screenshots summarized today when a plan leads the order, dollars when Gemini does.
    /// Switching the order crossfades one into the other; the figures roll.
    private var hero: some View {
        let hero = UsageSummary.hero(order: order, usage: model.summaryUsageToday, spent: spent, budget: budget)
        return ZStack(alignment: .topLeading) {
            switch hero {
            case let .screenshots(count, line, tokens):
                VStack(alignment: .leading, spacing: 6) {
                    heroFigure(Format.count(count, locale: .autoupdatingCurrent), value: Double(count))
                    heroLine(line)
                    if let tokens { heroSubline(tokens) }
                }
                .transition(Theme.Motion.transition(.opacity.combined(with: .offset(y: 6)), reduceMotion: reduceMotion))
            case let .dollars(spent, line, plans, fraction):
                VStack(alignment: .leading, spacing: 6) {
                    heroFigure(Format.money(spent, locale: .autoupdatingCurrent), value: spent)
                    heroLine(line)
                    if let plans { heroSubline(plans) }
                    SettingsMeter(fraction: fraction)
                        .padding(.top, 8)
                }
                .transition(Theme.Motion.transition(.opacity.combined(with: .offset(y: 6)), reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: hero.isScreenshots)
        .accessibilityElement(children: .combine)
    }

    private func heroFigure(_ text: String, value: Double) -> some View {
        Text(text)
            .font(ReaderTheme.Size.hero)
            .monospacedDigit()
            .foregroundStyle(ReaderTheme.text)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
            .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: value)
    }

    /// D5: `$0.18 left` and the like roll with the hero figure when today's spend changes.
    private func heroLine(_ text: String) -> some View {
        Text(text)
            .font(ReaderTheme.Size.rowTitle)
            .foregroundStyle(ReaderTheme.muted)
            .monospacedDigit()
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: text)
    }

    private func heroSubline(_ text: String) -> some View {
        Text(text)
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.faint)
            .monospacedDigit()
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var budgetRow: some View {
        SettingsRow(
            String(localized: "Daily budget", comment: "Setting"),
            detail: UsageSummary.budgetDetail(order: order, override: model.budgetOverrideUSD),
            note: model.settingNote("DAILY_BUDGET_USD")
        ) {
            HStack(spacing: 3) {
                Text(Self.currencySymbol).foregroundStyle(ReaderTheme.muted)
                TextField(String(localized: "Daily budget in dollars", comment: "VoiceOver"), text: $budgetText)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.leading)
                    .monospacedDigit()
                    .frame(width: 64)
                    .focused($budgetFocused)
                    .onSubmit(commitBudget)
            }
            .font(ReaderTheme.Size.control)
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).fill(ReaderTheme.field))
            .overlay(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                    .strokeBorder(budgetFocused ? ReaderTheme.accent : ReaderTheme.line)
            )
            .disabled(model.isSettingLocked("DAILY_BUDGET_USD"))
            // Committing on blur as well as on Return: a page left with a typed amount would
            // otherwise throw it away.
            .onChange(of: budgetFocused) { _, focused in if !focused { commitBudget() } }
        }
        // M3: where the budget banner and its notification land, ringed when they do.
        .settingsAnchor(.budget, model: model)
    }

    /// Dollars wherever the user is (docs/copy.md): `$`, or `US$` where the region says so.
    private static var currencySymbol: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = .autoupdatingCurrent
        formatter.currencyCode = "USD"
        return formatter.currencySymbol ?? "$"
    }

    private static func amount(_ usd: Double) -> String {
        Format.decimal(usd, places: 2, locale: .autoupdatingCurrent)
    }

    private func commitBudget() {
        let separator = Locale.autoupdatingCurrent.decimalSeparator ?? "."
        let typed = budgetText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: separator, with: ".")
        guard let value = Double(typed), value >= 0 else {
            budgetText = Self.amount(model.config.dailyBudgetUSD)
            model.settingsFailures["DAILY_BUDGET_USD"] = String(localized: "Enter an amount in dollars, like 2.00.", comment: "Setting error")
            return
        }
        guard abs(value - model.config.dailyBudgetUSD) > 0.000_1 else { return }
        if model.saveSetting("DAILY_BUDGET_USD", String(format: "%.2f", value), as: String(localized: "Daily budget", comment: "Setting")) {
            budgetText = Self.amount(value)
        }
    }

    // MARK: Storage

    private var storage: some View {
        let budgetBytes = Int64(model.config.screenshotDiskBudgetGB * Double(DiskBudget.bytesPerGiB))
        return SettingsGroup(String(localized: "Storage", comment: "Settings group")) {
            SettingsRow(
                String(localized: "Screenshots on disk", comment: "Setting"),
                detail: String(localized: "The oldest are deleted first when the limit is reached.", comment: "Setting detail"),
                note: model.settingNote("SCREENSHOT_DISK_BUDGET_GB")
            ) {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        SettingsValueText(L10n.format("%@ of", DiskBudget.humanBytes(model.screenshotBytes)))
                            .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.screenshotBytes)))
                            .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: model.screenshotBytes)
                        SettingsMenu(
                            label: String(localized: "Screenshots on disk", comment: "Setting"),
                            options: diskChoices.map { ($0, L10n.format("%@ GB", Format.decimal($0, places: $0.rounded() == $0 ? 0 : 1, locale: .autoupdatingCurrent))) },
                            selection: model.config.screenshotDiskBudgetGB
                        ) {
                            model.saveSetting("SCREENSHOT_DISK_BUDGET_GB", String($0), as: String(localized: "Screenshots on disk", comment: "Setting"))
                        }
                        .disabled(model.isSettingLocked("SCREENSHOT_DISK_BUDGET_GB"))
                    }
                    SettingsMeter(
                        fraction: budgetBytes > 0 ? Double(model.screenshotBytes) / Double(budgetBytes) : 0,
                        warnAbove: Self.diskWarnAbove
                    )
                    .frame(width: 180)
                }
            }
            SettingsRow(
                String(localized: "Data folder", comment: "Label"),
                detail: L10n.format(
                    "%@ · %@ in all", dataFolderName,
                    DiskBudget.humanBytes(model.screenshotBytes + (model.databaseBytes ?? 0))
                ),
                note: folderNote
            ) {
                HStack(spacing: 12) {
                    Button(String(localized: "Show in Finder", comment: "Button")) {
                        model.showInFinder(model.config.dataDir, creating: true)
                    }
                    .buttonStyle(.settingsLink)
                    // A11: a real way to pick the folder, written where the app reads it.
                    Button(String(localized: "Change…", comment: "Button")) {
                        Task { folderProblem = await model.chooseDataFolder() }
                    }
                    .buttonStyle(.settings)
                    .disabled(model.dataFolderLock != nil)
                }
            }
            .help(model.config.dataDir.path)
        }
    }

    /// D5: the disk meter turns warn past this share of its limit, where the oldest screenshots
    /// are about to go.
    private static let diskWarnAbove = 0.9

    /// H6: the folder Daytrace keeps on its own is named for what it holds, not for the old
    /// `Worklens` folder it sits in; one you chose is named as it is on disk.
    private var dataFolderName: String {
        let dir = model.config.dataDir.standardizedFileURL
        guard dir == Config.appSupportDataDir().standardizedFileURL else { return dir.lastPathComponent }
        return String(localized: "Daytrace data", comment: "Label")
    }

    private var folderNote: SettingsRowNote? {
        if let lock = model.dataFolderLock { return SettingsRowNote(text: lock) }
        return folderProblem.map { SettingsRowNote(text: $0, tone: .attention) }
    }

    private var diskChoices: [Double] {
        let offered: [Double] = [5, 10, 20, 50]
        let current = model.config.screenshotDiskBudgetGB
        return offered.contains(current) ? offered : (offered + [current]).sorted()
    }
}

// MARK: - Summaries per provider

/// C3: one card per way of summarizing — screenshots, tokens sent and returned, the average per
/// screenshot, dollars only where a call costs money — for today or the last 7 days. Switching
/// the range slides the segment and rolls the figures; the bar's hover splits the tokens.
private struct ProviderCards: View {
    @ObservedObject var model: AppModel
    @State private var range: UsageSummary.Range = .today

    var body: some View {
        let cards = UsageSummary.providerCards(
            order: SummaryProviders.effective(model.config),
            usage: range == .today ? model.summaryUsageToday : model.summaryUsageWeek,
            range: range
        )
        if !cards.isEmpty {
            SettingsGroup(
                String(localized: "Summaries", comment: "Settings group"),
                trailing: {
                    SettingsSegmented(
                        label: String(localized: "Range", comment: "VoiceOver"),
                        options: UsageSummary.Range.allCases.map { ($0, $0.title) },
                        selection: range
                    ) { range = $0 }
                }
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(cards) { ProviderCardView(card: $0, range: range) }
                }
                .padding(.top, 10)
            }
        }
    }
}

private struct ProviderCardView: View {
    let card: UsageSummary.ProviderCard
    let range: UsageSummary.Range
    @State private var tipX: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barHeight: CGFloat = 8

    var body: some View {
        PlanCardFrame(brand: brand, title: card.title, accessory: {
            if let money = card.money {
                Text(money)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: money)
            }
        }) {
            if let empty = card.empty {
                Text(empty)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.faint)
                    .padding(.top, 6)
                    .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    (Text(Format.count(card.screenshots, locale: .autoupdatingCurrent))
                        .font(ReaderTheme.Size.listTitle)
                        .foregroundColor(ReaderTheme.text)
                        + Text(" " + card.screenshotsWord)
                        .font(ReaderTheme.Size.control)
                        .foregroundColor(ReaderTheme.muted))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(card.screenshots)))
                    HStack(spacing: 12) {
                        ForEach(Array(card.figures.enumerated()), id: \.offset) { _, figure in
                            (Text(figure.before) + Text(figure.value).foregroundColor(ReaderTheme.text).fontWeight(.medium)
                                + Text(figure.after))
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .opacity : .numericText())
                        }
                    }
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    bar.padding(.top, 4)
                }
                .padding(.top, 6)
                .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: card)
                .transition(.opacity)
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: card.empty == nil)
        .zIndex(tipX == nil ? 0 : 1)
    }

    private var brand: BrandMark? {
        switch SummaryProvider(rawValue: card.provider) {
        case .claude: .claude
        case .codex: .openAI
        case .gemini: .gemini
        case nil: nil
        }
    }

    /// The provider's own shade: terracotta for Claude, the dark total bar for ChatGPT, and the
    /// palette's blue for Gemini.
    private var tint: Color {
        switch SummaryProvider(rawValue: card.provider) {
        case .claude: ReaderTheme.accent
        case .codex: ReaderTheme.totalBar
        // AppPalette's fifth family colour, the Gemini card's in the approved mock.
        case .gemini: Color(hex: AppPalette.family[4])
        case nil: ReaderTheme.muted
        }
    }

    /// Sent fresh, sent from cache, returned: three lengths on one track, as shares of the
    /// busiest card, so the cards read against each other.
    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let length = { (fraction: Double) -> CGFloat in fraction > 0 ? max(3, CGFloat(fraction) * width) : 0 }
            HStack(spacing: 0) {
                Rectangle().fill(tint).frame(width: length(card.freshFraction))
                Rectangle().fill(tint.opacity(0.42)).frame(width: length(card.cachedFraction))
                Rectangle().fill(tint).overlay(ReaderTheme.text.opacity(0.45)).frame(width: length(card.returnedFraction))
                Spacer(minLength: 0)
            }
            .frame(height: Self.barHeight)
            .background(ReaderTheme.line)
            .clipShape(Capsule())
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout), value: card)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(location): tipX = location.x
                case .ended: tipX = nil
                }
            }
            .overlay(alignment: .topLeading) {
                if let tipX {
                    tooltip
                        .fixedSize()
                        .alignmentGuide(.top) { $0[.bottom] + 8 }
                        .alignmentGuide(.leading) { size in
                            -min(max(0, tipX - size.width / 2), max(0, width - size.width))
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: tipX == nil)
        }
        .frame(height: Self.barHeight)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Tokens sent and returned", comment: "VoiceOver"))
        .accessibilityValue(card.tooltip.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
    }

    private var tooltip: some View {
        ReaderTooltip(
            title: card.title,
            value: range.title,
            rows: card.tooltip.map { (label: $0.indented ? "   " + $0.label : $0.label, value: $0.value) }
        )
    }
}

// MARK: - The chart

/// C4: thirty bars in screenshots, tokens or dollars, stacked by the way each day was summarized,
/// today brightened. Switching the unit morphs the bars in a quick left-to-right wave; hovering
/// dims the other days and the tooltip follows the pointer. Report spend from before the
/// reports were cut (2026-10-05) still shows in dollars, for the days it was spent on.
private struct SpendChart: View {
    @ObservedObject var model: AppModel
    @State private var metric: UsageSummary.Metric = .screenshots
    @State private var hovered: Int?
    @State private var tipIndex = 0
    /// Where the pointer is over the plot. A reference the chart does not observe, so moving the
    /// pointer redraws only the card that follows it.
    @State private var pointer = ChartPointer()
    /// False until the first frame, so the bars grow in once when the page opens.
    @State private var grown = false
    /// True once the opening sweep has finished; later changes use the layout spring.
    @State private var swept = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var today: String { DayBoundaries.dayString(Date()) }

    var body: some View {
        let days = UsageSummary.days(model.spendHistory, providers: model.providerDays, today: today)
        let order = UsageSummary.stackOrder(days)
        let peak = days.map { UsageSummary.total($0, metric: metric) }.max() ?? 0
        let ticks = UsageSummary.ticks(peak: peak, metric: metric)
        // Usage hover A: every unit's axis is drawn at once, the one in use showing, so switching
        // slides the old labels out and the new ones in rather than swapping them.
        let axes = Dictionary(uniqueKeysWithValues: UsageSummary.Metric.allCases.map { unit in
            (unit, UsageSummary.ticks(peak: days.map { UsageSummary.total($0, metric: unit) }.max() ?? 0, metric: unit))
        })
        let legend = UsageSummary.legend(days, order: SummaryProviders.effective(model.config))
        SettingsGroup(
            String(localized: "Last 30 days", comment: "Settings group"),
            trailing: {
                HStack(spacing: 14) {
                    Button(String(localized: "Copy as CSV", comment: "Button")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SpendCSV.render(model.spendHistory), forType: .string)
                        model.settingsToast(String(localized: "Copied 30 days as CSV", comment: "Toast"))
                    }
                    .buttonStyle(.settingsLink)
                    .disabled(model.spendHistory.isEmpty)
                    SettingsSegmented(
                        label: String(localized: "Unit", comment: "VoiceOver"),
                        options: UsageSummary.Metric.allCases.map { ($0, $0.title) },
                        selection: metric
                    ) { metric = $0 }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                chart(days, order: order, ticks: ticks, axes: axes)
                    .padding(.top, 10)
                    .frame(height: 190)
                if !legend.isEmpty { legendRow(legend) }
            }
        }
        .onAppear {
            guard !grown else { return }
            if reduceMotion {
                grown = true
                swept = true
            } else {
                // After the first frame, so there is a zero height to grow from.
                DispatchQueue.main.async { grown = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.sweepLength) { swept = true }
            }
        }
    }

    private func chart(
        _ days: [UsageSummary.Day], order: [String], ticks: [Double], axes: [UsageSummary.Metric: [Double]]
    ) -> some View {
        let top = ticks.last ?? 1
        // Wide enough for `US$ 1,50`, the longest a region writes a tick.
        let axis: CGFloat = 56
        let bottom: CGFloat = 22
        return GeometryReader { proxy in
            let plotHeight = proxy.size.height - bottom
            let plotWidth = proxy.size.width - axis
            let step = plotWidth / CGFloat(max(days.count, 1))
            let barWidth = step * 0.62
            ZStack(alignment: .topLeading) {
                // The gridlines glide to the new unit's places; a line the new axis does not
                // have fades.
                ForEach(Array(ticks.enumerated()), id: \.offset) { index, tick in
                    Rectangle()
                        .fill(index == 0 ? ReaderTheme.faint : ReaderTheme.line)
                        .frame(width: plotWidth, height: 1)
                        .offset(x: axis, y: plotHeight * (1 - CGFloat(tick / top)))
                        .transition(.opacity)
                }
                .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: ticks)
                // Usage hover A: each unit's labels on a layer of their own. The one in use is
                // up; switching, the old slides away and the new slides in from the other side,
                // the way the unit picker moved (a plain crossfade under Reduce Motion).
                ForEach(UsageSummary.Metric.allCases, id: \.self) { unit in
                    let unitTicks = axes[unit] ?? []
                    let unitTop = unitTicks.last ?? 1
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(unitTicks.enumerated()), id: \.offset) { _, tick in
                            Text(UsageSummary.tickLabel(tick, metric: unit))
                                .font(ReaderTheme.Size.chip)
                                .foregroundStyle(ReaderTheme.faint)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: axis - 8, alignment: .trailing)
                                .offset(y: plotHeight * (1 - CGFloat(tick / unitTop)) - 7)
                        }
                    }
                    .opacity(unit == metric ? 1 : 0)
                    .offset(y: reduceMotion ? 0 : axisShift(unit))
                    .animation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.26), value: metric)
                    .accessibilityHidden(true)
                }
                // Usage hover A: a soft band behind the day being read, gliding with the card,
                // as the Today chart's does.
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment)
                    .fill(ReaderTheme.active)
                    .frame(width: step, height: plotHeight + 12)
                    .offset(x: axis + CGFloat(tipIndex) * step, y: -6)
                    .opacity(hovered != nil ? 0.55 : 0)
                    .animation(Theme.Motion.wash(entering: hovered != nil, reduceMotion: reduceMotion), value: hovered == nil)
                    .accessibilityHidden(true)
                ForEach(Array(days.enumerated()), id: \.element.day) { index, day in
                    let isToday = day.day == today
                    let segments = UsageSummary.segments(day, metric: metric, order: order)
                    VStack(spacing: 0) {
                        ForEach(segments.reversed()) { segment in
                            Rectangle()
                                .fill(color(segment.key, today: isToday))
                                .frame(width: barWidth, height: grown ? height(segment.value, top: top, plot: plotHeight) : 0)
                        }
                    }
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: ReaderTheme.Radius.bar, topTrailingRadius: ReaderTheme.Radius.bar))
                    .frame(width: barWidth, height: plotHeight, alignment: .bottom)
                    .opacity(hovered != nil && hovered != index ? 0.42 : 1)
                    .animation(Theme.Motion.wash(entering: hovered != nil, reduceMotion: reduceMotion), value: hovered)
                    .animation(barAnimation(index), value: BarState(metric: metric, grown: grown, segments: segments))
                    .offset(x: axis + CGFloat(index) * step + (step - barWidth) / 2)
                    // One VoiceOver stop per day.
                    Rectangle()
                        .fill(Color.clear)
                        .frame(width: step, height: plotHeight)
                        .offset(x: axis + CGFloat(index) * step)
                        .accessibilityElement()
                        .accessibilityLabel(UsageSummary.label(day: day.day, today: today))
                        .accessibilityValue(spokenValue(day, order: order))
                    if index % 7 == 1 || isToday {
                        Text(isToday ? String(localized: "Today", comment: "Chart") : shortDay(day.day))
                            .font(ReaderTheme.Size.chip)
                            .foregroundStyle(isToday ? ReaderTheme.muted : ReaderTheme.faint)
                            .fixedSize()
                            .frame(width: 60)
                            .offset(x: axis + CGFloat(index) * step + step / 2 - 30, y: plotHeight + 6)
                    }
                }
                // One hover area for the whole plot, so moving across bars never drops the tooltip
                // between them. The pointer is read in the chart's own space, the one the bars are
                // placed in: read in the area's local space it came back still counting the axis,
                // so the bar three days to the right of the pointer lit up.
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .frame(width: plotWidth, height: plotHeight)
                    .offset(x: axis)
                    .onContinuousHover(coordinateSpace: .named(Self.plotSpace)) { phase in
                        switch phase {
                        case let .active(location):
                            pointer.location = location
                            hover(UsageSummary.barIndex(
                                atX: Double(location.x), leading: Double(axis),
                                step: Double(step), count: days.count))
                        case .ended:
                            hover(nil)
                        }
                    }
                    .accessibilityHidden(true)
            }
            .coordinateSpace(name: Self.plotSpace)
            // C4: the tooltip floats in an overlay, so showing it never moves the plot, the
            // legend or the date axis. It follows the pointer, beside it on whichever side has
            // room. Only the card reads the pointer, so a move redraws the card and not the bars.
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .overlay(alignment: .topLeading) {
                if hovered != nil, days.indices.contains(tipIndex) {
                    let tip = UsageSummary.tooltip(days[tipIndex], metric: metric, order: order, today: today)
                    PointerTooltip(pointer: pointer, bounds: proxy.size, floor: axis) {
                        ReaderTooltip(
                            title: tip.title,
                            value: tip.value,
                            rows: tip.rows.map { (label: $0.label, value: $0.value) },
                            sentences: tip.empty.map { [$0] } ?? []
                        )
                    }
                    .transition(.opacity)
                }
            }
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered == nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Summaries for the last 30 days", comment: "VoiceOver"))
    }

    /// What animates a bar: the unit, the first grow-in, and a new reading while the page is open.
    private struct BarState: Equatable {
        let metric: UsageSummary.Metric
        let grown: Bool
        let segments: [UsageSummary.Segment]
    }

    /// D5: as the page opens the bars rise left to right in one sweep, on the curve Today's
    /// waterfall rises on (a named exception to the tokens, like it), each 14 ms after the one to
    /// its left. After that, the layout spring with a few milliseconds between bars. No movement
    /// under Reduce Motion.
    private func barAnimation(_ index: Int) -> Animation? {
        if reduceMotion { return nil }
        guard swept else {
            return Self.rise.delay(Self.sweepDelay + Double(index) * Self.sweepStagger)
        }
        return Theme.Motion.layout.delay(Double(index) * 0.007)
    }

    /// Where a unit's axis labels wait while another unit is up: the ones before it in the picker
    /// above, the ones after it below, so a switch slides them the way the picker moved.
    private func axisShift(_ unit: UsageSummary.Metric) -> CGFloat {
        let all = UsageSummary.Metric.allCases
        guard unit != metric, let here = all.firstIndex(of: unit), let shown = all.firstIndex(of: metric) else { return 0 }
        return here < shown ? -8 : 8
    }

    /// The space the bars are laid out in, which the hover reads the pointer in.
    private static let plotSpace = "SpendChart.plot"

    private static let rise: Animation = .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5)
    private static let sweepDelay = 0.12
    private static let sweepStagger = 0.014
    /// The whole sweep: the last bar's delay and its rise, and a little to spare.
    private static let sweepLength = sweepDelay + 30 * sweepStagger + 0.6

    /// The band and the card's figures move to the day under the pointer at once: a glide behind
    /// the pointer read as lag.
    private func hover(_ index: Int?) {
        guard index != hovered else { return }
        if let index {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { tipIndex = index }
        }
        hovered = index
    }

    private func height(_ value: Double, top: Double, plot: CGFloat) -> CGFloat {
        guard value > 0, top > 0 else { return 0 }
        return max(2, plot * CGFloat(min(1, value / top)))
    }

    private func spokenValue(_ day: UsageSummary.Day, order: [String]) -> String {
        let tip = UsageSummary.tooltip(day, metric: metric, order: order, today: today)
        if let empty = tip.empty { return empty }
        return ([tip.value] + tip.rows.map { "\($0.label) \($0.value)" }).joined(separator: ", ")
    }

    /// Each summarizer's shade, today's brightened: Claude a soft terracotta with today in full
    /// terracotta, ChatGPT the dark total bar, Gemini the plain bar with today a shade darker.
    private func color(_ key: String, today: Bool) -> Color {
        switch SummaryProvider(rawValue: key) {
        case .claude: return today ? ReaderTheme.accent : ReaderTheme.accent.opacity(0.52)
        case .codex: return ReaderTheme.totalBar
        case .gemini: return today ? ReaderTheme.faint : ReaderTheme.bar
        case nil: return today ? ReaderTheme.muted : ReaderTheme.active
        }
    }

    private func legendRow(_ keys: [String]) -> some View {
        HStack(spacing: 12) {
            ForEach(keys, id: \.self) { key in
                legendItem(UsageSummary.providerTitle(key), color: color(key, today: false))
            }
            if keys.contains(SummaryProvider.claude.rawValue) {
                legendItem(
                    L10n.format("Today on your %@ plan", SummaryConnection.name(.claude)),
                    color: ReaderTheme.accent)
            }
        }
        .padding(.leading, 56)
        .font(ReaderTheme.Size.chip)
        .foregroundStyle(ReaderTheme.muted)
    }

    private func legendItem(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
    }

    private func shortDay(_ day: String) -> String {
        guard let date = DayBoundaries.range(day: day)?.start else { return day }
        return Format.shortDate(date, timeZone: .current, locale: .autoupdatingCurrent)
    }
}

/// Where the pointer is over the Usage chart, published only to the card that follows it.
private final class ChartPointer: ObservableObject {
    @Published var location: CGPoint = .zero
}

/// A card that sits beside the pointer, below and to the right of it, or to the left when the
/// right has no room, and always inside `bounds`.
private struct PointerTooltip<Content: View>: View {
    @ObservedObject var pointer: ChartPointer
    let bounds: CGSize
    /// The leftmost the card may go: past the axis labels.
    let floor: CGFloat
    @ViewBuilder let content: Content
    @State private var size: CGSize = .zero

    private var gap: CGFloat { 14 }

    var body: some View {
        content
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .offset(x: x, y: y)
            .allowsHitTesting(false)
    }

    private var x: CGFloat {
        let right = pointer.location.x + gap
        if right + size.width <= bounds.width { return right }
        return max(floor, pointer.location.x - gap - size.width)
    }

    private var y: CGFloat {
        max(-10, min(pointer.location.y + gap, bounds.height - size.height))
    }
}
