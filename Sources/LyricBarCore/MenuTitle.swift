import Foundation

public enum MenuTitle {
    /// Cuts `text` to at most `limit` characters, ending in an ellipsis when something was left out.
    public static func shorten(_ text: String, to limit: Int) -> String {
        guard limit >= 1 else { return "" }
        guard text.count > limit else { return text }
        guard limit > 1 else { return "…" }
        let head = String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }
}
