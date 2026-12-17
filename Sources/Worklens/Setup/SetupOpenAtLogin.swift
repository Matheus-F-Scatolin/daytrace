import SwiftUI
import WorklensCore

/// The Ready page's "Open Daytrace when you log in" card (H4).
///
/// The switch is on by default, and only records what the person wants: **Done** applies it
/// (`AppModel.applySetupOpenAtLogin`), and the footer shows the Login Items sheet when macOS
/// holds the new login item switched off, which for this self-signed app is the usual answer.
/// The decisions and the words are `OpenAtLoginSetup`'s, in WorklensCore, where they are tested.
struct SetupOpenAtLoginCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Drawn off for a moment, then flipped on, so the default is seen being set rather than
    /// missed. Under Reduce Motion it is simply on.
    @State private var revealed = false

    /// How long the switch shows off before it flips on.
    private static let revealDelay: Duration = .milliseconds(450)

    var body: some View {
        if OpenAtLoginSetup.showsSwitch(model.launchAtLogin.setupStatus) {
            HStack(alignment: .center, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: Theme.Space.row) {
                    Text(OpenAtLoginSetup.switchTitle)
                        .font(Theme.Text.statusTitle)
                    Text(OpenAtLoginSetup.switchBody)
                        .font(Theme.Text.rowBody)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                SettingsSwitch(
                    label: OpenAtLoginSetup.switchTitle,
                    isOn: Binding(
                        get: { revealed && model.setupOpenAtLogin },
                        set: {
                            revealed = true
                            model.setupOpenAtLogin = $0
                        }
                    )
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .task { await reveal() }
        }
    }

    /// The switch's own track animates the change, and drops the knob's travel under Reduce
    /// Motion; this only decides when.
    private func reveal() async {
        guard !revealed else { return }
        if reduceMotion || !model.setupOpenAtLogin {
            revealed = true
            return
        }
        try? await Task.sleep(for: Self.revealDelay)
        revealed = true
    }
}

extension LaunchAtLogin.State {
    /// The state as `OpenAtLoginSetup` decides on it.
    var setupStatus: OpenAtLoginSetup.Status {
        switch self {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .disabled, .notFound: return .off
        case .unavailable: return .unavailable
        }
    }
}

extension AppModel {
    /// **Done**'s half of the Ready page's switch: registers Daytrace as a login item, or removes
    /// it when the switch was turned off, and answers whether the Login Items sheet comes next.
    func applySetupOpenAtLogin() -> Bool {
        refreshLaunchAtLogin()
        let wantsOn = setupOpenAtLogin
        switch OpenAtLoginSetup.change(wantsOn: wantsOn, current: launchAtLogin.setupStatus) {
        case .register: setLaunchAtLogin(true)
        case .unregister: setLaunchAtLogin(false)
        case .none: break
        }
        return OpenAtLoginSetup.asksForApproval(wantsOn: wantsOn, after: launchAtLogin.setupStatus)
    }
}

extension View {
    /// The sheet **Done** raises when macOS lists Daytrace under Login Items switched off. Either
    /// button finishes the window; one opens Login Items first. Turning it on there is the
    /// person's own step.
    func setupLoginItemsApproval(isPresented: Binding<Bool>, model: AppModel, finish: @escaping () -> Void) -> some View {
        alert(OpenAtLoginSetup.approvalTitle, isPresented: isPresented) {
            Button(OpenAtLoginSetup.approvalLater, role: .cancel) { finish() }
            Button(OpenAtLoginSetup.approvalOpen) {
                model.openLoginItemsSettings()
                finish()
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text(OpenAtLoginSetup.approvalBody)
        }
    }
}
