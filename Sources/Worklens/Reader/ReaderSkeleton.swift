import SwiftUI
import WorklensCore

/// E7: a page still building, drawn in its own shape: the title, the facts and six bar ghosts on
/// Today; the title, seven day headers and a few block ghosts on Weeks. It shows only once the
/// build has taken `ReaderLoading.skeletonDelay`, and a shimmer sweeps it every 1.3 s; under
/// Reduce Motion it stays still.
struct ReaderSkeleton: View {
    let place: ReaderPlace
    /// Off on Today while its own header is already up above it.
    var showsTitle = true
    /// Today's plot, when the page around it has already measured itself. Nil is the whole page,
    /// which measures its own.
    var plotHeight: CGFloat?

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let plotHeight {
                shimmering(ghosts(plot: plotHeight, grid: 0))
            } else {
                GeometryReader { geometry in
                    let page = Double(geometry.size.height)
                    shimmering(ghosts(
                        plot: CGFloat(ReaderLayout.plotHeight(page: page)),
                        grid: CGFloat(ReaderLayout.gridHeight(page: page - ReaderLayout.weekHeader))
                    ))
                }
            }
        }
            .opacity(shown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .task {
                try? await Task.sleep(for: .seconds(ReaderLoading.skeletonDelay))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: ReaderLoading.skeletonFadeIn)) {
                    shown = true
                }
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Loading", comment: "VoiceOver: a reader page still building"))
    }

    private func shimmering(_ ghosts: some View) -> some View {
        ghosts.overlay { if !reduceMotion { shimmer.mask { ghosts } } }
    }

    @ViewBuilder
    private func ghosts(plot: CGFloat, grid: CGFloat) -> some View {
        switch place {
        case .today: today(plot: plot)
        case .weeks: weeks(grid: grid)
        }
    }

    private func ghost(width: CGFloat? = nil, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip)
            .fill(ReaderTheme.line)
            .frame(width: width, height: height)
    }

    /// The bars' heights, as fractions of the plot: the shape of an ordinary day.
    private static let barHeights: [CGFloat] = [0.58, 0.40, 0.30, 0.22, 0.26, 0.92]

    private func today(plot: CGFloat) -> some View {
        VStack(spacing: 12) {
            if showsTitle { ghost(width: 260, height: 30).padding(.top, 24) }
            HStack(spacing: 28) {
                ghost(width: 90, height: 14)
                ghost(width: 120, height: 14)
                ghost(width: 100, height: 14)
            }
            GeometryReader { geometry in
                let width = geometry.size.width - 34
                let gap = width / CGFloat(Self.barHeights.count)
                ZStack(alignment: .topLeading) {
                    ForEach(0..<4, id: \.self) { line in
                        Rectangle().fill(ReaderTheme.line)
                            .frame(width: width, height: 1)
                            .offset(x: 34, y: CGFloat(line) * plot / 3)
                    }
                    ForEach(Array(Self.barHeights.enumerated()), id: \.offset) { index, height in
                        ghost(width: gap * 0.56, height: plot * height)
                            .offset(x: 34 + CGFloat(index) * gap + gap * 0.22, y: plot * (1 - height))
                    }
                }
            }
            .frame(height: plot)
            .padding(.top, 30)
        }
        .frame(maxWidth: ReaderTheme.columnWidth)
        // Inside Today the page's own padding is already round it.
        .padding(.horizontal, showsTitle ? 28 : 0)
        .frame(maxWidth: .infinity)
    }

    private func weeks(grid: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsTitle {
                ghost(width: 300, height: 26).padding(.top, 18)
                ghost(width: 220, height: 12)
            }
            GeometryReader { geometry in
                let column = (geometry.size.width - 50) / 7
                ZStack(alignment: .topLeading) {
                    ForEach(0..<7, id: \.self) { day in
                        ghost(width: column - 8, height: 26)
                            .offset(x: 50 + CGFloat(day) * column + 4)
                        if day < 5 {
                            ghost(width: column - 8, height: 70 + CGFloat(day % 3) * 30)
                                .offset(x: 50 + CGFloat(day) * column + 4, y: 70 + CGFloat(day) * 24)
                            ghost(width: column - 8, height: 60 + CGFloat(day % 2) * 24)
                                .offset(x: 50 + CGFloat(day) * column + 4, y: 260 + CGFloat(day % 2) * 30)
                        }
                    }
                }
            }
            .frame(height: grid)
            .padding(.top, 24)
        }
        .padding(.horizontal, 28)
    }

    /// A lighter band, swept left to right across the ghosts.
    private var shimmer: some View {
        TimelineView(.animation) { context in
            GeometryReader { geometry in
                let band = geometry.size.width * 0.5
                let phase = ReaderLoading.shimmerPhase(at: context.date.timeIntervalSinceReferenceDate)
                LinearGradient(
                    colors: [ReaderTheme.list.opacity(0), ReaderTheme.list, ReaderTheme.list.opacity(0)],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(width: band)
                .offset(x: -band + CGFloat(phase) * (geometry.size.width + band))
            }
        }
        .allowsHitTesting(false)
    }
}

/// E7: "← → to change day", once, floating over the bottom of the Today page. An overlay, so it
/// takes no room: nothing under it moves when it fades away.
struct ReaderArrowHintCapsule: View {
    var body: some View {
        Text(ReaderArrowHint.text)
            .font(ReaderTheme.Size.chip.weight(.medium))
            .foregroundStyle(ReaderTheme.accentInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(ReaderTheme.accentSoft)
                    .shadow(color: ReaderTheme.tooltipShadow.opacity(0.6), radius: 4, y: 2)
            )
            .fixedSize()
            .allowsHitTesting(false)
    }
}
