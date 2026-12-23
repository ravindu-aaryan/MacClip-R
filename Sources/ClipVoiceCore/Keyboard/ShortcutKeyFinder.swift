/// Finds the key that types a shortcut letter in a keyboard layout.
/// Pure. `character` gives what a key types with Command held, or nil.
public enum ShortcutKeyFinder {
    /// Key codes 0...50 (the typing keys, not the keypad), lowest first. Case is ignored.
    public static func keyCode(for letter: Character, character: (UInt16) -> String?) -> UInt16? {
        let wanted = letter.lowercased()
        return (UInt16(0)...50).first { character($0)?.lowercased() == wanted }
    }
}
