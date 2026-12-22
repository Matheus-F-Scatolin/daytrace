import AppKit
import SwiftUI
import WorklensCore

/// Settings → Advanced → **Remove Daytrace** (H9): leaving without going back to GitHub.
///
/// The row opens a sheet that lists what goes, read from `uninstall.sh --list` before anything is
/// touched, with "Also delete your data" unticked; ticking it says what goes, and the button names
/// it. Then it hands off to the same script with `--yes` (and `--delete-data` only if ticked) and
/// `--gui`: the script quits Daytrace, removes what the sheet listed and says how it went in a
/// macOS dialog, since the app is gone by then. The script comes from the app's own Resources, so leaving does
/// not depend on the checkout it was built from.
struct RemoveDaytraceGroup: View {
    @ObservedObject var model: AppModel
    @State private var sheetShown = false

    var body: some View {
        // The rehearsal has its own cleaner (`make rehearse-clean`); this would remove the real app.
        if AppIdentity.current == .main, UninstallFlow.scriptURL != nil {
            SettingsGroup(String(localized: "Remove Daytrace", comment: "Settings group")) {
                SettingsRow(
                    String(localized: "Uninstall Daytrace", comment: "Setting"),
                    detail: String(
                        localized: "Shows what goes before anything is removed, and keeps your data unless you say so.",
                        comment: "Setting detail"
                    )
                ) {
                    Button(String(localized: "Uninstall Daytrace…", comment: "Button")) { sheetShown = true }
                        .buttonStyle(.settings)
                }
            }
            .sheet(isPresented: $sheetShown) {
                UninstallSheet(model: model) { sheetShown = false }
            }
        }
    }
}

/// Finds and runs the bundled `uninstall.sh`.
@MainActor
final class UninstallFlow: ObservableObject {
    enum Phase: Equatable {
        case looking
        case ready
        case removing
        case failed(String)
    }

    @Published private(set) var phase: Phase = .looking
    /// What the script found. It stays on screen while it is removed.
    @Published private(set) var plan: UninstallPlan?

    /// The app's own copy first; a `swift run` from a checkout uses the checkout's.
    static var scriptURL: URL? {
        if let bundled = Bundle.main.url(forResource: "uninstall", withExtension: "sh") { return bundled }
        let local = AppModel.repoRoot?.appendingPathComponent("scripts/uninstall.sh")
        return local.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func look() async {
        guard let script = UninstallFlow.scriptURL else {
            phase = .failed(String(localized: "Daytrace couldn't find its uninstaller.", comment: "Uninstall error"))
            return
        }
        let output = await Task.detached { () -> String? in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path, "--list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self)
        }.value
        guard let output else {
            phase = .failed(String(localized: "Daytrace couldn't work out what to remove.", comment: "Uninstall error"))
            return
        }
        plan = UninstallPlan.parse(output)
        phase = .ready
    }

    /// Hands off. The script quits this app within a second or two; the dialog it shows at the
    /// end is the result.
    func remove(deleteData: Bool) {
        guard let script = UninstallFlow.scriptURL else { return }
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("daytrace-uninstall.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, "--yes", "--gui"] + (deleteData ? ["--delete-data"] : [])
        process.standardInput = FileHandle.nullDevice
        if let handle = try? FileHandle(forWritingTo: log) {
            process.standardOutput = handle
            process.standardError = handle
        }
        // The script quits this app before it removes anything, so a run that ends while the
        // app is still here stopped short (a `die`, an app it could not quit): its own dialog
        // says why, and the sheet must not sit on "Removing…" with Cancel greyed out. A clean
        // exit with the app still running means it was not an installed copy; it is gone now.
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor in
                guard let self, self.phase == .removing else { return }
                if status == 0 {
                    NSApp.terminate(nil)
                } else {
                    Log.ui.info("uninstall: uninstall.sh stopped with status \(status)")
                    self.phase = .failed(L10n.format(
                        "Daytrace wasn't removed. What happened is in %@.", log.path
                    ))
                }
            }
        }
        do {
            try process.run()
            phase = .removing
            Log.ui.info("uninstall: handed off to uninstall.sh (delete data: \(deleteData))")
        } catch {
            phase = .failed(String(localized: "Daytrace couldn't start its uninstaller.", comment: "Uninstall error"))
        }
    }
}

struct UninstallSheet: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @StateObject private var flow = UninstallFlow()
    @State private var deleteData = false
    @State private var days: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Uninstall Daytrace?", comment: "Sheet title"))
                .font(ReaderTheme.Size.rowTitle.weight(.semibold))
            Text(String(localized: "These go. Daytrace quits first.", comment: "Sheet detail"))
                .foregroundStyle(ReaderTheme.muted)
            content
                .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: flow.phase)
            buttons.padding(.top, 6)
        }
        .font(ReaderTheme.Size.small)
        .foregroundStyle(ReaderTheme.text)
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .background(ReaderTheme.surface)
        .task {
            if let db = model.db { days = UninstallPlan.capturedDays(db) }
            await flow.look()
        }
    }

    @ViewBuilder private var content: some View {
        switch flow.phase {
        case .looking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(localized: "Looking at what Daytrace put on this Mac…", comment: "Uninstall"))
                    .foregroundStyle(ReaderTheme.muted)
            }
            .padding(.vertical, 8)
        case .ready:
            if let plan = flow.plan { list(plan, removing: false) }
        case .removing:
            if let plan = flow.plan { list(plan, removing: true) }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(localized: "Removing… Daytrace quits in a moment, and a window says how it went.", comment: "Uninstall"))
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case let .failed(line):
            Text(line)
                .foregroundStyle(ReaderTheme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func list(_ plan: UninstallPlan, removing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if plan.isEmpty {
                Text(String(localized: "Nothing of Daytrace's setup is on this Mac apart from your data.", comment: "Uninstall"))
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            }
            ForEach(plan.items) { item in
                HStack(spacing: 10) {
                    Image(systemName: UninstallSheet.symbol(item.kind))
                        .frame(width: 18)
                        .foregroundStyle(ReaderTheme.muted)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                        Text(item.detail)
                            .font(ReaderTheme.Size.axis)
                            .foregroundStyle(ReaderTheme.muted)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if removing { ProgressView().controlSize(.mini) }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                Divider().overlay(ReaderTheme.line)
            }
            if plan.claudeDesktopOpen {
                Text(String(
                    localized: "Claude Desktop is open, so its entry stays. Quit Claude Desktop first to take it out too.",
                    comment: "Uninstall note"
                ))
                .font(ReaderTheme.Size.axis)
                .foregroundStyle(ReaderTheme.muted)
                // The whole sentence, wrapped: truncated it lost the part that says what to do.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            }
            if let data = plan.data {
                Toggle(isOn: $deleteData.animation(layout)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(localized: "Also delete your data", comment: "Checkbox"))
                        Text(UninstallPlan.dataLine(kilobytes: data.kilobytes, days: days))
                            .font(ReaderTheme.Size.axis)
                            .foregroundStyle(ReaderTheme.muted)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(removing)
                .padding(.top, 10)
                if deleteData {
                    Text(UninstallPlan.deleteDataWarning(days: days))
                        .foregroundStyle(ReaderTheme.accentInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.leading, 19)
                        .settingsReveal()
                }
            }
        }
    }

    private var buttons: some View {
        HStack {
            Spacer()
            Button(String(localized: "Cancel", comment: "Button")) { close() }
                .buttonStyle(.settings)
                .keyboardShortcut(.cancelAction)
                .disabled(flow.phase == .removing)
            Button {
                flow.remove(deleteData: deleteData)
            } label: {
                // The button says what it will do: the words crossfade and its width follows.
                ZStack {
                    if deleteData {
                        Text(String(localized: "Uninstall and delete data", comment: "Button"))
                            .transition(.opacity.animation(Theme.Motion.status(reduceMotion: reduceMotion)))
                    } else {
                        Text(String(localized: "Uninstall", comment: "Button"))
                            .transition(.opacity.animation(Theme.Motion.status(reduceMotion: reduceMotion)))
                    }
                }
                .fixedSize()
            }
            .buttonStyle(.settingsDanger)
            .disabled(!canUninstall)
        }
    }

    private var layout: Animation { Theme.Motion.animation(.layout, reduceMotion: reduceMotion) }

    private var canUninstall: Bool {
        guard flow.phase == .ready, let plan = flow.plan else { return false }
        return !plan.isEmpty || (deleteData && plan.data != nil)
    }

    static func symbol(_ kind: UninstallPlan.Kind) -> String {
        switch kind {
        case .app: return "macwindow"
        case .cert: return "key"
        case .mcp: return "puzzlepiece.extension"
        case .permissions: return "lock"
        case .google: return "calendar"
        case .prefs: return "gearshape"
        case .command: return "terminal"
        case .source: return "arrow.down.circle"
        }
    }
}
