//  KeyCodeMap.swift  (Mac)
//
//  Turns a human-written shortcut string ("cmd+shift+r", "space", "f5")
//  into a (CGKeyCode, CGEventFlags) pair for CGEvent keyboard synthesis.
//
//  Virtual key codes are the ANSI/US layout constants from
//  <Carbon/HIToolbox/Events.h>. They are *physical* key positions, not
//  characters, which is why this is a fixed table rather than something
//  derived from the character — the same table Karabiner/BTT ship.

import CoreGraphics

public struct ParsedShortcut {
    public let keyCode: CGKeyCode
    public let flags: CGEventFlags
}

public enum KeyCodeMap {

    /// Parse "cmd+shift+r" → keycode for R + [.maskCommand, .maskShift].
    /// Returns nil if the non-modifier token isn't recognized.
    public static func parse(_ shortcut: String) -> ParsedShortcut? {
        let tokens = shortcut
            .lowercased()
            .split(whereSeparator: { $0 == "+" || $0 == "-" || $0 == " " })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }

        var flags: CGEventFlags = []
        var keyToken: String?

        for token in tokens {
            if let modifier = modifiers[token] {
                flags.insert(modifier)
            } else {
                // Last non-modifier token wins (there should be exactly one).
                keyToken = token
            }
        }

        guard let keyToken, let code = keyCodes[keyToken] else { return nil }
        return ParsedShortcut(keyCode: code, flags: flags)
    }

    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "⌘": .maskCommand,
        "shift": .maskShift, "⇧": .maskShift,
        "opt": .maskAlternate, "option": .maskAlternate, "alt": .maskAlternate, "⌥": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl, "⌃": .maskControl,
        "fn": .maskSecondaryFn,
    ]

    /// US-ANSI virtual key codes.
    private static let keyCodes: [String: CGKeyCode] = [
        // Letters
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
        "j": 38, "k": 40, "n": 45, "m": 46,
        // Digits
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26,
        "8": 28, "9": 25, "0": 29,
        // Symbols
        "=": 24, "equal": 24,
        "-": 27, "minus": 27,
        "]": 30, "rightbracket": 30,
        "[": 33, "leftbracket": 33,
        "'": 39, "quote": 39,
        ";": 41, "semicolon": 41,
        "\\": 42, "backslash": 42,
        ",": 43, "comma": 43,
        "/": 44, "slash": 44,
        ".": 47, "period": 47,
        "`": 50, "grave": 50, "backtick": 50,
        // Whitespace / editing
        "return": 36, "enter": 36,
        "tab": 48,
        "space": 49, "spacebar": 49,
        "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53,
        "forwarddelete": 117, "del": 117,
        // Navigation
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        // Function keys
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]
}
