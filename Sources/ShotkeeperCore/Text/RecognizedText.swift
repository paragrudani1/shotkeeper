import Foundation

/// The pure rules that turn recognized lines into the text a row stores (spec "Text recognition: where it runs").
public enum RecognizedText {
    /// Safety cap on the stored text, in characters, so one row cannot bloat the index (spec decision 10). Cut text
    /// stays within it too: the marker and its line break count against the cap.
    public static let maximumLength = 100_000
    /// The last line of text that was cut at `maximumLength`. The index has no "truncated" column, so the mark is in
    /// the text itself, where search, Copy Text and the user all see it.
    public static let truncationMarker = "[Text cut here: longer than 100,000 characters]"
    /// Room left for the recognized lines when the text is cut: `maximumLength` minus "\n" and `truncationMarker`.
    static let lengthBeforeMarker = maximumLength - 1 - truncationMarker.count

    /// The text to store for `lines`: in reading order (`readingOrder(_:)`), whitespace-only lines dropped, the rest
    /// joined with "\n". Nothing left → `.noText`. At most `maximumLength` characters: longer text keeps only the whole
    /// lines that fit in `lengthBeforeMarker` (the first `lengthBeforeMarker` characters when not even the first line
    /// fits), then `truncationMarker` on its own line, so the stored text is never longer than `maximumLength`.
    public static func result(from lines: [RecognizedLine]) -> TextRecognitionResult {
        let kept = readingOrder(lines).map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !kept.isEmpty else { return .noText }
        var length = 0 // the lines so far joined with "\n", counted as we go (String.count walks the whole string)
        var fitsBeforeMarker = 0 // how many lines fit with room left for the marker
        for (count, line) in kept.enumerated() {
            length += (count == 0 ? 0 : 1) + line.count
            guard length <= maximumLength else {
                let head = fitsBeforeMarker == 0 ? String(kept[0].prefix(lengthBeforeMarker))
                    : kept.prefix(fitsBeforeMarker).joined(separator: "\n")
                return .text(head + "\n" + truncationMarker)
            }
            if length <= lengthBeforeMarker { fitsBeforeMarker = count + 1 }
        }
        return .text(kept.joined(separator: "\n"))
    }

    /// Top to bottom, then left to right. Lines on the same baseline form one row: a line joins the row started by
    /// the highest line not yet placed when their vertical centres are less than half the smaller box height apart.
    static func readingOrder(_ lines: [RecognizedLine]) -> [RecognizedLine] {
        // Vision's origin is the bottom left, so a larger centre is higher up.
        func centre(_ line: RecognizedLine) -> Double { line.boundingBox.y + line.boundingBox.height / 2 }
        var rows: [[RecognizedLine]] = []
        for line in lines.sorted(by: { centre($0) > centre($1) }) {
            if let anchor = rows.last?.first,
               centre(anchor) - centre(line) < min(anchor.boundingBox.height, line.boundingBox.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.boundingBox.x < $1.boundingBox.x } }
    }
}
