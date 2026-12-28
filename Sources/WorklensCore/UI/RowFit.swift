import Foundation

/// Whether a row's controls sit beside its text or on a line of their own under it.
///
/// Controls keep their own width and the text gets what is left, which with enough of them was a
/// column a few letters wide. This keeps a width the text can always be read at.
public enum RowFit {
    /// The narrowest a row's text may be before the controls move under it: about five words.
    public static let readableText: Double = 200

    /// - Parameters:
    ///   - room: The row's whole width.
    ///   - inset: What comes before the text, such as a glyph and the gap after it.
    ///   - text: The text's width on one line, without the inset.
    ///   - controls: The controls' width, 0 when the row has none.
    ///   - spacing: The gap between the text and the controls.
    ///   - minimum: The narrowest the text may be. Text shorter than this only needs its own width.
    public static func sitsBeside(
        room: Double, inset: Double, text: Double, controls: Double,
        spacing: Double, minimum: Double = readableText
    ) -> Bool {
        guard controls > 0 else { return true }
        // Half a point, for widths SwiftUI has rounded to the pixel.
        return room - controls - spacing - inset + 0.5 >= min(text, minimum)
    }
}
