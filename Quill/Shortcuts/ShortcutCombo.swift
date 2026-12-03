import AppKit
import SwiftUI

struct ShortcutModifiers: OptionSet, Hashable, Sendable, Codable {
    let rawValue: UInt

    static let control = ShortcutModifiers(rawValue: 1 << 0)
    static let option = ShortcutModifiers(rawValue: 1 << 1)
    static let shift = ShortcutModifiers(rawValue: 1 << 2)
    static let command = ShortcutModifiers(rawValue: 1 << 3)

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if contains(.control) { result.insert(.control) }
        if contains(.option) { result.insert(.option) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.command) { result.insert(.command) }
        return result
    }
}

struct ShortcutCombo: Hashable, Sendable, Codable {
    let key: String
    let modifiers: ShortcutModifiers

    init(key: String, modifiers: ShortcutModifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        var modifiers: ShortcutModifiers = []
        let flags = event.modifierFlags
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        guard var key = Self.key(for: event) else { return nil }
        if key == "=" {
            key = "+"
            modifiers.remove(.shift)
        }
        self.modifiers = modifiers
        self.key = key
    }

    var keyEquivalent: KeyEquivalent? {
        if key.count == 1, let character = key.first {
            return KeyEquivalent(character)
        }
        switch key {
        case "upArrow": return .upArrow
        case "downArrow": return .downArrow
        case "leftArrow": return .leftArrow
        case "rightArrow": return .rightArrow
        case "return": return .return
        case "tab": return .tab
        case "space": return .space
        case "escape": return .escape
        case "delete": return .delete
        default:
            guard let scalar = Self.functionKeyScalars[key].flatMap(Unicode.Scalar.init) else {
                return nil
            }
            return KeyEquivalent(Character(scalar))
        }
    }

    private static let functionKeyScalars: [String: UInt32] = [
        "f1": 0xF704, "f2": 0xF705, "f3": 0xF706, "f4": 0xF707,
        "f5": 0xF708, "f6": 0xF709, "f7": 0xF70A, "f8": 0xF70B,
        "f9": 0xF70C, "f10": 0xF70D, "f11": 0xF70E, "f12": 0xF70F,
    ]

    var keyboardShortcut: KeyboardShortcut? {
        guard let keyEquivalent else { return nil }
        return KeyboardShortcut(keyEquivalent, modifiers: modifiers.eventModifiers)
    }

    var glyphs: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + Self.keyGlyph(for: key)
    }

    var isFunctionKey: Bool {
        if key.count == 1 { return false }
        guard key.hasPrefix("f"), key.count > 1 else { return false }
        return Int(key.dropFirst()) != nil
    }

    var hasCommandOrControl: Bool {
        modifiers.contains(.command) || modifiers.contains(.control)
    }

    static func keyGlyph(for key: String) -> String {
        if key.count == 1 { return key.uppercased() }
        switch key {
        case "upArrow": return "↑"
        case "downArrow": return "↓"
        case "leftArrow": return "←"
        case "rightArrow": return "→"
        case "return": return "↩"
        case "tab": return "⇥"
        case "space": return "Space"
        case "escape": return "⎋"
        case "delete": return "⌫"
        default: return key.uppercased()
        }
    }

    private static func key(for event: NSEvent) -> String? {
        if let named = namedKeys[event.keyCode] {
            return named
        }
        if let base = ansiKeys[event.keyCode] {
            return base
        }
        guard let characters = event.charactersIgnoringModifiers,
              characters.count == 1,
              let character = characters.lowercased().first
        else { return nil }
        return String(character)
    }

    private static let namedKeys: [UInt16: String] = [
        36: "return",
        48: "tab",
        49: "space",
        51: "delete",
        53: "escape",
        123: "leftArrow",
        124: "rightArrow",
        125: "downArrow",
        126: "upArrow",
    ]

    private static let ansiKeys: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
        38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "n", 46: "m", 47: ".", 50: "`",
        96: "f5", 97: "f6", 98: "f7", 99: "f3", 100: "f8", 101: "f9",
        103: "f11", 109: "f10", 111: "f12", 118: "f4", 120: "f2", 122: "f1",
    ]
}
