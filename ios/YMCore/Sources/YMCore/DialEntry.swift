/// A number being typed on a keypad, edited at a caret.
public struct DialEntry: Equatable, Sendable {
    public private(set) var text = ""
    public private(set) var cursor = 0

    public init(_ text: String = "") { replace(with: text) }

    public static func isDialable(_ c: Character) -> Bool { c.isASCII && (c.isNumber || "+*#".contains(c)) }

    /// What can be dialed out of any pasted text, Persian and Arabic digits included.
    public static func dialable(_ s: String) -> String { OTPExtractor.normalizeDigits(s).filter(isDialable) }

    public mutating func insert(_ s: String) {
        let added = Self.dialable(s)
        text.insert(contentsOf: added, at: text.index(text.startIndex, offsetBy: cursor))
        cursor += added.count
    }

    public mutating func deleteBackward() {
        guard cursor > 0 else { return }
        text.remove(at: text.index(text.startIndex, offsetBy: cursor - 1))
        cursor -= 1
    }

    public mutating func replace(with s: String) {
        text = Self.dialable(s)
        cursor = text.count
    }

    public mutating func moveCursor(to position: Int) { cursor = min(max(position, 0), text.count) }
}
