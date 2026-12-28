import SwiftUI
import WorklensCore

/// What opens under the Calendar row while Google's consent page is open in the browser (B5):
/// a bar that says something is happening, the one waiting line the sheet shows too, the way back
/// to a page you closed, and a way out. Nothing is stored until Google answers.
struct GoogleWaitingStrip: View {
    let reopen: () -> Void
    let cancel: () -> Void
    /// How far in from the row's leading edge: past the glyph under a row, none in the sheet (B2).
    var inset: CGFloat = 42

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView()
                .progressViewStyle(.linear)
                .controlSize(.small)
                .tint(ReaderTheme.accent)
                .accessibilityHidden(true)
            ControlsRow {
                Text(CalendarRow.waitingLine)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            } controls: {
                Button(String(localized: "Open it again", comment: "Button"), action: reopen)
                    .buttonStyle(.settingsLink)
                Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                    .buttonStyle(.settings)
            }
            Text(CalendarRow.unverifiedHint)
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, inset)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .onAppear {
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [.announcement: CalendarRow.waitingLine]
            )
        }
    }
}
