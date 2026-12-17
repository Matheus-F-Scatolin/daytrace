import SwiftUI
import WorklensCore

/// The pieces a Connections setup sheet is drawn with, so it looks like the ivory page that
/// opened it rather than a stock macOS panel (B2, B7): the source's glyph beside a serif title,
/// lines that say what happened in the hint colours, fields with an accent ring while you type in
/// them, and a footer under a hairline.

/// The glyph, "Set up Calendar" in the serif, and the one sentence that says what it is for.
struct SetupSheetHeader: View {
    let systemName: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ConnectionGlyph(systemName: systemName)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(ReaderTheme.Size.listTitle)
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One line about what happened or what to know: a check in green, a warning in the warn colour,
/// an i in muted. Takes the place of `SettingsNote`'s system colours inside a sheet.
struct SetupSheetLine: View {
    let text: String
    var level: StatusLevel = .muted

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: level.hintSymbol).imageScale(.small)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(ReaderTheme.Size.small)
        .foregroundStyle(level.hintColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A credential field: its label above, the ivory field, and the accent ring while it has focus.
/// Always a `SecureField`: paste works, the value is never drawn, and this app takes screenshots
/// for a living.
struct SetupSheetSecureField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var editable = true
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(ReaderTheme.Size.small.weight(.medium))
                .foregroundStyle(ReaderTheme.muted)
            SecureField(prompt, text: $text)
                .textFieldStyle(SettingsFieldStyle())
                .focused($focused)
                .disabled(!editable)
                .overlay(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                        .strokeBorder(ReaderTheme.accent, lineWidth: 1.5)
                        .opacity(focused ? 1 : 0)
                )
                .background(
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.field + 2)
                        .fill(ReaderTheme.accentSoft)
                        .padding(-2.5)
                        .opacity(focused ? 1 : 0)
                )
                .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: focused)
                .accessibilityLabel(label)
        }
    }
}

/// The footer: a hairline across the sheet, then the buttons, right-aligned unless `leading`
/// puts one on the left.
struct SetupSheetFooter<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            SettingsHairline()
            HStack(spacing: 10) {
                leading
                Spacer(minLength: 0)
                trailing
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .background(ReaderTheme.canvas)
    }
}

extension SetupSheetFooter where Leading == EmptyView {
    init(@ViewBuilder trailing: () -> Trailing) {
        self.init(leading: { EmptyView() }, trailing: trailing)
    }
}

/// The numbered steps, each with the page it sends you to, in a panel: numbers in small rings,
/// the words in the text colour, the link in the accent's ink.
struct SetupSheetSteps: View {
    let steps: [IntegrationStep]

    var body: some View {
        SettingsPanel {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(steps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: "\(step.number)")
                            .font(ReaderTheme.Size.axis.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(ReaderTheme.muted)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(ReaderTheme.surface))
                            .overlay(Circle().strokeBorder(ReaderTheme.line))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.text)
                                .foregroundStyle(ReaderTheme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if let link = step.link, let label = step.linkLabel {
                                Link(label, destination: link)
                                    .foregroundStyle(ReaderTheme.accentInk)
                            }
                        }
                        .padding(.top, 1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The sheet's content arriving (B7): macOS slides the sheet down from the title bar, and what is
/// in it settles a few points after, on the entrance spring. Only a fade under Reduce Motion.
private struct SetupSheetEntrance: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : -10)
            .onAppear {
                withAnimation(Theme.Motion.animation(.entrance, reduceMotion: reduceMotion)) { shown = true }
            }
    }
}

extension View {
    func setupSheetEntrance() -> some View { modifier(SetupSheetEntrance()) }
}
