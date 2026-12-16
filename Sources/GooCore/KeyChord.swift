import Foundation

// The key table and the aliases are adapted from Freefall's
// `src/freefall/act/keys.py` (https://github.com/walidboulanouar/freefall),
// MIT licence, Copyright (c) 2026 Freefall contributors. The notice is in
// THIRD_PARTY_NOTICES.md.

/// A key and the modifiers held with it, as macOS virtual key codes.
///
/// Pure data, so the parsing and the refusals are tested without a keyboard.
/// The app turns it into two `CGEvent`s and nothing else.
public struct KeyChord: Equatable, Sendable {
    public enum Modifier: String, CaseIterable, Sendable {
        // In the order macOS writes them in menus: ⌃⌥⇧⌘.
        case control, option, shift, command, function

        public var symbol: String {
            switch self {
            case .control: return "\u{2303}"
            case .option: return "\u{2325}"
            case .shift: return "\u{21E7}"
            case .command: return "\u{2318}"
            case .function: return "fn "
            }
        }
    }

    /// Held down, in menu order and without repeats.
    public let modifiers: [Modifier]
    /// The canonical name of the key: "t", "=", "tab", "pagedown".
    public let key: String

    public init(_ modifiers: [Modifier], _ key: String) {
        self.modifiers = Modifier.allCases.filter(modifiers.contains)
        self.key = key
    }

    /// The ANSI virtual key code. Nil only for a chord built by hand with a
    /// key the table does not have; `parse` never makes one.
    public var keyCode: UInt16? { Self.keyCodes[key] }

    /// How a menu would write it: ⌘⇧T, ⌃Tab.
    public var symbols: String {
        let named: [String: String] = [
            "tab": "Tab", "return": "Return", "space": "Space", "delete": "\u{232B}",
            "forwarddelete": "\u{2326}", "escape": "Esc", "left": "\u{2190}", "right": "\u{2192}",
            "up": "\u{2191}", "down": "\u{2193}", "pageup": "Page Up", "pagedown": "Page Down",
            "home": "Home", "end": "End",
        ]
        return modifiers.map(\.symbol).joined() + (named[key] ?? key.uppercased())
    }

    /// Chords that quit, close or delete. Goo says no to these whatever the
    /// settings say.
    ///
    /// The rest of the instant grammar can only move the view. A spelled-out
    /// chord can do anything the keyboard can, and these are the ones where a
    /// mishearing loses somebody's work: "press command W" heard from "press
    /// command V" closes the window they were pasting into. The user can
    /// still press them; Goo will not do it for them.
    public var isDestructive: Bool {
        let command = modifiers.contains(.command)
        if command, ["q", "w", "delete", "forwarddelete"].contains(key) { return true }
        // Force Quit.
        if command, modifiers.contains(.option), key == "escape" { return true }
        return false
    }

    // MARK: - Parsing what was said

    /// The chord in `words`, the words after "press": "command shift t",
    /// "cmd+t", "the escape key", "command plus", "down arrow". Nil for
    /// anything that is not exactly one key with modifiers before it.
    public static func parse(_ words: [String]) -> KeyChord? {
        var tokens: [String] = []
        for word in words {
            if word == "+" { tokens.append("plus"); continue }
            if word == "-" { tokens.append("minus"); continue }
            tokens += word.split(whereSeparator: { $0 == "+" || $0 == "-" }).map(String.init)
        }
        if tokens.first == "the" { tokens.removeFirst() }
        while let last = tokens.last, ["key", "keys", "button"].contains(last), tokens.count > 1 {
            tokens.removeLast()
        }
        tokens = joinTwoWordKeys(tokens)

        // "command plus t": a "plus" between keys is the speaker's "+".
        // "command plus" on its own is the key itself, which is zoom in.
        var spoken: [String] = []
        for (index, token) in tokens.enumerated() {
            if token == "plus", index < tokens.count - 1 { continue }
            spoken.append(token)
        }
        guard let last = spoken.last, (1...5).contains(spoken.count) else { return nil }

        var modifiers: [Modifier] = []
        for word in spoken.dropLast() {
            guard let modifier = modifierNames[word], !modifiers.contains(modifier) else { return nil }
            modifiers.append(modifier)
        }
        // A modifier is not a key to press on its own.
        guard modifierNames[last] == nil, let key = canonicalKey(last) else { return nil }
        return KeyChord(modifiers, key)
    }

    static func joinTwoWordKeys(_ tokens: [String]) -> [String] {
        let pairs: [String: String] = [
            "page up": "pageup", "page down": "pagedown", "forward delete": "forwarddelete",
            "space bar": "space", "left arrow": "left", "right arrow": "right",
            "up arrow": "up", "down arrow": "down", "arrow left": "left",
            "arrow right": "right", "arrow up": "up", "arrow down": "down",
            "caps lock": "capslock", "back space": "delete",
        ]
        var out: [String] = []
        var index = 0
        while index < tokens.count {
            if index + 1 < tokens.count, let joined = pairs[tokens[index] + " " + tokens[index + 1]] {
                out.append(joined)
                index += 2
            } else {
                out.append(tokens[index])
                index += 1
            }
        }
        return out
    }

    static let modifierNames: [String: Modifier] = [
        "command": .command, "cmd": .command, "\u{2318}": .command,
        "shift": .shift, "\u{21E7}": .shift,
        "option": .option, "alt": .option, "opt": .option, "\u{2325}": .option,
        "control": .control, "ctrl": .control, "\u{2303}": .control,
        "fn": .function, "function": .function,
    ]

    static let keyAliases: [String: String] = [
        "enter": "return", "esc": "escape", "escape": "escape", "backspace": "delete",
        "spacebar": "space", "minus": "-", "dash": "-", "hyphen": "-", "equal": "=",
        "equals": "=", "plus": "=", "comma": ",", "period": ".", "dot": ".", "full stop": ".",
        "slash": "/", "backslash": "\\", "semicolon": ";", "quote": "'", "apostrophe": "'",
        "backtick": "`", "grave": "`", "left bracket": "[", "right bracket": "]",
        "pgup": "pageup", "pgdn": "pagedown", "del": "forwarddelete",
        // The recogniser spells some digits out.
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
        "six": "6", "seven": "7", "eight": "8", "nine": "9",
    ]

    static func canonicalKey(_ word: String) -> String? {
        let key = keyAliases[word] ?? word
        return keyCodes[key] == nil ? nil : key
    }

    /// ANSI layout. A letter on another layout lands on the key in the same
    /// place, which is what every synthetic shortcut on the Mac does.
    static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
        "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "=": 24, "-": 27, "]": 30, "[": 33, "'": 39, ";": 41, "\\": 42, ",": 43, "/": 44,
        ".": 47, "`": 50,
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126, "capslock": 57,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98,
        "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]
}
