import CryptoKit
import Foundation

/// Rules for clipboard text and for telling two copies apart.
public enum ClipText {
    /// Text worth keeping: not empty, not only whitespace, and not enormous.
    public static func isWorthKeeping(_ text: String, maxLength: Int = 1_000_000) -> Bool {
        !text.allSatisfy(\.isWhitespace) && text.utf8.count <= maxLength
    }

    /// One line for a list row: whitespace runs collapse to one space, long text is cut with an ellipsis.
    public static func preview(_ text: String, maxLength: Int = 120) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > maxLength else { return line }
        return line.prefix(maxLength).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// A stable fingerprint, so copying the same thing twice keeps one entry.
    public static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func fingerprint(text: String) -> String {
        fingerprint(Data(text.utf8))
    }
}
