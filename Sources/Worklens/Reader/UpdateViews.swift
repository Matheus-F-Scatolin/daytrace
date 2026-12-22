import AppKit
import SwiftUI
import WorklensCore

// H5: everything an update draws. `UpdateFlow` holds the state; these only draw it and call back.

/// "Update ready" at the foot of the rail, above the gear: a soft terracotta tile with a dot that
/// pulses once when it arrives. A click opens the popover with Restart now and Tonight; while the
/// update runs the tile says how far it has got, and the popover shows the three steps.
struct UpdateReadyPill: View {
    @ObservedObject var flow: UpdateFlow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    @State private var hovered = false

    var body: some View {
        // The container animates the pill in and out: the poller and the run change `phase`
        // outside any view, so there is no `withAnimation` around them.
        VStack(spacing: 0) { pill }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: flow.showsPill)
    }

    @ViewBuilder private var pill: some View {
        if flow.showsPill {
            Button { flow.popoverShown.toggle() } label: {
                VStack(spacing: 3) {
                    Circle()
                        .fill(ReaderTheme.accent)
                        .frame(width: 7, height: 7)
                        .scaleEffect(pulse ? 1.25 : 1)
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(muted ? ReaderTheme.muted : ReaderTheme.accentInk)
                .padding(.vertical, 5)
                .frame(width: 46)
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem)
                        .fill(muted ? ReaderTheme.active : ReaderTheme.accentSoft)
                        .brightness(hovered && !muted ? -0.03 : 0)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(ReaderPressStyle(scale: MotionToken.railPressScale))
            .onHover { hovered = $0 }
            .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
            .accessibilityLabel(label)
            .popover(isPresented: $flow.popoverShown, arrowEdge: .trailing) {
                UpdatePopover(flow: flow)
            }
            .transition(Theme.Motion.transition(
                .scale(scale: 0.6).combined(with: .opacity), reduceMotion: reduceMotion
            ))
            .task {
                // One pulse, 600 ms there and back, as it arrives. None under Reduce Motion.
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeInOut(duration: 0.3)) { pulse = true }
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(.easeInOut(duration: 0.3)) { pulse = false }
            }
        }
    }

    private var muted: Bool { flow.phase == .tonight }

    private var label: String {
        switch flow.phase {
        case .tonight:
            return String(localized: "Restarts tonight", comment: "Rail pill")
        case let .running(progress):
            return Format.percent(progress.overallPercent, locale: .autoupdatingCurrent)
        default:
            return String(localized: "Update ready", comment: "Rail pill")
        }
    }
}

/// The ivory popover beside the pill: the choice, then the run.
struct UpdatePopover: View {
    @ObservedObject var flow: UpdateFlow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case let .running(progress) = flow.phase {
                running(progress)
            } else {
                choice
            }
        }
        .font(ReaderTheme.Size.small)
        .foregroundStyle(ReaderTheme.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 260, alignment: .leading)
        .background(ReaderTheme.surface)
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "A new version of Daytrace is ready", comment: "Popover title"))
                .font(ReaderTheme.Size.rowTitle.weight(.semibold))
            Text(String(localized: "It builds while you work, then restarts in about 10 seconds and opens on this page.", comment: "Popover detail"))
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
            HStack {
                Button(String(localized: "Tonight", comment: "Button")) { flow.restartTonight() }
                    .buttonStyle(.settings)
                    .disabled(flow.phase == .tonight)
                Spacer()
                Button(String(localized: "Restart now", comment: "Button")) { flow.restartNow() }
                    .buttonStyle(.settingsPrimary)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func running(_ progress: UpdateProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Updating Daytrace", comment: "Popover title"))
                .font(ReaderTheme.Size.rowTitle.weight(.semibold))
            HStack(spacing: 10) {
                ForEach(Array(UpdateProgress.stepNames.enumerated()), id: \.offset) { index, name in
                    Text(name)
                        .font(ReaderTheme.Size.axis.weight(index == progress.stepIndex ? .semibold : .regular))
                        .foregroundStyle(
                            index < progress.stepIndex ? ReaderTheme.ok
                                : index == progress.stepIndex ? ReaderTheme.text : ReaderTheme.faint
                        )
                }
            }
            UpdateMeter(fraction: Double(progress.overallPercent) / 100)
                .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: progress.overallPercent)
            Text(progress.detailLine())
                .font(ReaderTheme.Size.axis)
                .foregroundStyle(ReaderTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A thin terracotta bar on the bar colour.
private struct UpdateMeter: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ReaderTheme.bar)
                Capsule().fill(ReaderTheme.accent)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - On the window

extension View {
    /// The toast at the top of the page, the "Restarting…" dim while the new build is put in
    /// place, and the failure sheet.
    func updateOverlays(_ flow: UpdateFlow) -> some View {
        modifier(UpdateOverlays(flow: flow))
    }
}

private struct UpdateOverlays: ViewModifier {
    @ObservedObject var flow: UpdateFlow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if restarting {
                    ZStack {
                        ReaderTheme.canvas.opacity(0.72)
                        Text(String(localized: "Restarting…", comment: "Overlay"))
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.muted)
                    }
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if let toast = flow.toast {
                    UpdateToastView(flow: flow, toast: toast)
                        .padding(.top, 10)
                        .id(toast.id)
                        .transition(Theme.Motion.transition(
                            .move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion
                        ))
                }
            }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: flow.toast)
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: restarting)
            .sheet(isPresented: $flow.failureShown) {
                UpdateFailedSheet(flow: flow)
            }
    }

    private var restarting: Bool {
        if case let .running(progress) = flow.phase { return progress.stage == .installing || progress.stage == .done }
        return false
    }
}

/// "Updated just now · What changed", dark on the ivory page. It stays while the pointer is on it
/// and leaves by itself otherwise; What changed unfolds the pill to the change's one-line title.
private struct UpdateToastView: View {
    @ObservedObject var flow: UpdateFlow
    let toast: UpdateFlow.Toast
    @State private var expanded = false
    @State private var hovered = false
    @State private var pointerLeft = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hold: Double? {
        UpdatePending.toastHold(hovered: hovered, expanded: expanded, pointerLeft: pointerLeft)
    }

    var body: some View {
        // Both texts share the leading edge while one fades into the other.
        ZStack(alignment: .leading) {
            if expanded {
                Text(toast.detail ?? toast.text)
                    .transition(.opacity.animation(Theme.Motion.crossfade))
            } else {
                HStack(spacing: 8) {
                    Text(toast.text)
                    if toast.detail != nil {
                        Button(String(localized: "What changed", comment: "Toast link")) { unfold() }
                            .buttonStyle(.plain)
                            .underline()
                            .opacity(0.85)
                    }
                }
                .fixedSize()
                .transition(.opacity.animation(Theme.Motion.crossfade))
            }
        }
        .lineLimit(1)
        .font(ReaderTheme.Size.chip)
        .foregroundStyle(ReaderTheme.canvas)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .clipShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.pill))
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.pill).fill(ReaderTheme.text)
                .shadow(color: ReaderTheme.tooltipShadow, radius: 9, y: 4)
        )
        .onHover { inside in
            pointerLeft = hovered && !inside
            hovered = inside
        }
        .frame(maxWidth: expanded ? Theme.ReaderWindow.toastWidth : Theme.ReaderWindow.cardWidth)
        .task(id: hold) {
            guard let hold else { return }
            try? await Task.sleep(for: .seconds(hold))
            // A cancelled wait (the pointer came back, or What changed) is not the end of it.
            guard !Task.isCancelled else { return }
            flow.dismissToast(toast.id)
        }
        .accessibilityElement(children: .combine)
    }

    private func unfold() {
        pointerLeft = false
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { expanded = true }
    }
}

/// "The update didn't build": the old build is still running and capture carries on. The last
/// errors are one click away, and Try again builds it again.
private struct UpdateFailedSheet: View {
    @ObservedObject var flow: UpdateFlow
    @State private var showsLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "The update didn't build", comment: "Sheet title"))
                .font(ReaderTheme.Size.rowTitle.weight(.semibold))
            Text(L10n.format("Daytrace is still running %@, and capture carries on.", WorklensVersion.short))
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if showsLog, case let .failed(tail) = flow.phase, !tail.isEmpty {
                ScrollView {
                    Text(tail)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(ReaderTheme.muted)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 140)
                .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).fill(ReaderTheme.list))
            }
            HStack {
                Button(showsLog
                    ? String(localized: "Hide log", comment: "Button")
                    : String(localized: "Show log", comment: "Button")
                ) { showsLog.toggle() }
                    .buttonStyle(.settings)
                Spacer()
                Button(String(localized: "Close", comment: "Button")) { flow.dismissFailure() }
                    .buttonStyle(.settings)
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Try again", comment: "Button")) { flow.retry() }
                    .buttonStyle(.settingsPrimary)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .font(ReaderTheme.Size.small)
        .foregroundStyle(ReaderTheme.text)
        .padding(18)
        .frame(width: 360, alignment: .leading)
        .background(ReaderTheme.surface)
    }
}

// MARK: - The menu

/// The menu's update row (H5). The menu is a native `NSMenu`, so this is text: the offer, how far
/// a run has got, or the failure, with the click that does the one thing it names.
struct UpdateMenuRow: View {
    @ObservedObject var flow: UpdateFlow

    var body: some View {
        switch flow.phase {
        case .idle:
            EmptyView()
        case .ready:
            Button(String(localized: "Restart to update Daytrace", comment: "Menu row")) { flow.restartNow() }
        case .tonight:
            Text(String(localized: "Update ready: restarts tonight", comment: "Menu row"))
        case let .running(progress):
            Text(progress.menuLine())
        case .failed:
            Button(String(localized: "The update didn't build…", comment: "Menu row")) { flow.showFailure() }
        }
    }
}

// MARK: - Settings

/// Beside Settings → General → Updates' line, when this copy cannot update: the one fix for the
/// one cause the line names.
struct UpdateBlockButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var flow: UpdateFlow

    var body: some View {
        if let block = flow.block {
            fixButton(block.fix)
            if let second = block.secondFix { fixButton(second).disabled(flow.isRunning) }
        }
    }

    private func fixButton(_ fix: UpdateBlock.Fix) -> some View {
        Button(UpdateBlock.title(fix)) {
            switch fix {
            case .showFolder:
                if let repo = AppModel.repoRoot { NSWorkspace.shared.activateFileViewerSelecting([repo]) }
            case .howToFix:
                model.openTroubleshooting(.permissionAskedAgain)
            case .switchToMain:
                model.switchToMainAndRestart()
            }
        }
        .buttonStyle(.settings)
    }
}
