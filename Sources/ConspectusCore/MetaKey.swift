import Foundation

/// The bytes a terminal sends for Option+key when Option acts as Meta, in the
/// legacy encoding (no kitty keyboard protocol active): ESC followed by the
/// key's character, e.g. ⌥B → "\u{1b}b".
///
/// Why this exists: SwiftTerm emits the ESC and the character as two separate
/// writes to the pty. yazi reads input through crossterm, which has no escape
/// timeout — an ESC that arrives alone is the Esc key. In yazi's rename field
/// ⌥B then became Esc (insert → normal mode) plus `b`, and a second ⌥B
/// cancelled the input (reproduced with a 2 ms gap between the two writes).
/// The app sends the result of this function as ONE write instead.
///
/// `charactersIgnoringModifiers` is NSEvent's field of the same name (it keeps
/// Shift, so ⌥⇧B gives "B"). Returns nil when there is nothing to encode
/// here: empty input, more than one character, or an AppKit function key
/// (arrows, F-keys, Home/End — Unicode private-use range U+F700–U+F8FF),
/// which SwiftTerm encodes itself.
public func metaKeySequence(charactersIgnoringModifiers chars: String) -> String? {
    guard chars.unicodeScalars.count == 1, let scalar = chars.unicodeScalars.first else { return nil }
    if (0xF700...0xF8FF).contains(scalar.value) { return nil }
    return "\u{1b}" + chars
}
