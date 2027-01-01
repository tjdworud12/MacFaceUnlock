import Foundation

public struct ASCIIKeyStroke: Equatable, Sendable {
    public let keyCode: UInt16
    public let needsShift: Bool

    public init(keyCode: UInt16, needsShift: Bool) {
        self.keyCode = keyCode
        self.needsShift = needsShift
    }
}

/// US ANSI hardware virtual key codes (`kVK_ANSI_*`) for printable ASCII (`0x20...0x7E`).
/// Using real key codes + Shift modifier ensures macOS secure password fields accept every
/// character reliably instead of dropping `virtualKey: 0` synthetic Unicode events.
public enum ASCIIKeyMap {
    public static func stroke(for scalar: Unicode.Scalar) -> ASCIIKeyStroke? {
        guard scalar.value >= 0x20 && scalar.value <= 0x7E else {
            return nil
        }
        return table[Character(scalar)]
    }

    public static func isPureASCII(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7E }
    }

    private static let table: [Character: ASCIIKeyStroke] = [
        // Letters (lowercase)
        "a": ASCIIKeyStroke(keyCode: 0, needsShift: false),
        "s": ASCIIKeyStroke(keyCode: 1, needsShift: false),
        "d": ASCIIKeyStroke(keyCode: 2, needsShift: false),
        "f": ASCIIKeyStroke(keyCode: 3, needsShift: false),
        "h": ASCIIKeyStroke(keyCode: 4, needsShift: false),
        "g": ASCIIKeyStroke(keyCode: 5, needsShift: false),
        "z": ASCIIKeyStroke(keyCode: 6, needsShift: false),
        "x": ASCIIKeyStroke(keyCode: 7, needsShift: false),
        "c": ASCIIKeyStroke(keyCode: 8, needsShift: false),
        "v": ASCIIKeyStroke(keyCode: 9, needsShift: false),
        "b": ASCIIKeyStroke(keyCode: 11, needsShift: false),
        "q": ASCIIKeyStroke(keyCode: 12, needsShift: false),
        "w": ASCIIKeyStroke(keyCode: 13, needsShift: false),
        "e": ASCIIKeyStroke(keyCode: 14, needsShift: false),
        "r": ASCIIKeyStroke(keyCode: 15, needsShift: false),
        "y": ASCIIKeyStroke(keyCode: 16, needsShift: false),
        "t": ASCIIKeyStroke(keyCode: 17, needsShift: false),
        "o": ASCIIKeyStroke(keyCode: 31, needsShift: false),
        "u": ASCIIKeyStroke(keyCode: 32, needsShift: false),
        "i": ASCIIKeyStroke(keyCode: 34, needsShift: false),
        "p": ASCIIKeyStroke(keyCode: 35, needsShift: false),
        "l": ASCIIKeyStroke(keyCode: 37, needsShift: false),
        "j": ASCIIKeyStroke(keyCode: 38, needsShift: false),
        "k": ASCIIKeyStroke(keyCode: 40, needsShift: false),
        "n": ASCIIKeyStroke(keyCode: 45, needsShift: false),
        "m": ASCIIKeyStroke(keyCode: 46, needsShift: false),

        // Letters (uppercase)
        "A": ASCIIKeyStroke(keyCode: 0, needsShift: true),
        "S": ASCIIKeyStroke(keyCode: 1, needsShift: true),
        "D": ASCIIKeyStroke(keyCode: 2, needsShift: true),
        "F": ASCIIKeyStroke(keyCode: 3, needsShift: true),
        "H": ASCIIKeyStroke(keyCode: 4, needsShift: true),
        "G": ASCIIKeyStroke(keyCode: 5, needsShift: true),
        "Z": ASCIIKeyStroke(keyCode: 6, needsShift: true),
        "X": ASCIIKeyStroke(keyCode: 7, needsShift: true),
        "C": ASCIIKeyStroke(keyCode: 8, needsShift: true),
        "V": ASCIIKeyStroke(keyCode: 9, needsShift: true),
        "B": ASCIIKeyStroke(keyCode: 11, needsShift: true),
        "Q": ASCIIKeyStroke(keyCode: 12, needsShift: true),
        "W": ASCIIKeyStroke(keyCode: 13, needsShift: true),
        "E": ASCIIKeyStroke(keyCode: 14, needsShift: true),
        "R": ASCIIKeyStroke(keyCode: 15, needsShift: true),
        "Y": ASCIIKeyStroke(keyCode: 16, needsShift: true),
        "T": ASCIIKeyStroke(keyCode: 17, needsShift: true),
        "O": ASCIIKeyStroke(keyCode: 31, needsShift: true),
        "U": ASCIIKeyStroke(keyCode: 32, needsShift: true),
        "I": ASCIIKeyStroke(keyCode: 34, needsShift: true),
        "P": ASCIIKeyStroke(keyCode: 35, needsShift: true),
        "L": ASCIIKeyStroke(keyCode: 37, needsShift: true),
        "J": ASCIIKeyStroke(keyCode: 38, needsShift: true),
        "K": ASCIIKeyStroke(keyCode: 40, needsShift: true),
        "N": ASCIIKeyStroke(keyCode: 45, needsShift: true),
        "M": ASCIIKeyStroke(keyCode: 46, needsShift: true),

        // Digits & shifted symbols
        "1": ASCIIKeyStroke(keyCode: 18, needsShift: false),
        "!": ASCIIKeyStroke(keyCode: 18, needsShift: true),
        "2": ASCIIKeyStroke(keyCode: 19, needsShift: false),
        "@": ASCIIKeyStroke(keyCode: 19, needsShift: true),
        "3": ASCIIKeyStroke(keyCode: 20, needsShift: false),
        "#": ASCIIKeyStroke(keyCode: 20, needsShift: true),
        "4": ASCIIKeyStroke(keyCode: 21, needsShift: false),
        "$": ASCIIKeyStroke(keyCode: 21, needsShift: true),
        "5": ASCIIKeyStroke(keyCode: 23, needsShift: false),
        "%": ASCIIKeyStroke(keyCode: 23, needsShift: true),
        "6": ASCIIKeyStroke(keyCode: 22, needsShift: false),
        "^": ASCIIKeyStroke(keyCode: 22, needsShift: true),
        "7": ASCIIKeyStroke(keyCode: 26, needsShift: false),
        "&": ASCIIKeyStroke(keyCode: 26, needsShift: true),
        "8": ASCIIKeyStroke(keyCode: 28, needsShift: false),
        "*": ASCIIKeyStroke(keyCode: 28, needsShift: true),
        "9": ASCIIKeyStroke(keyCode: 25, needsShift: false),
        "(": ASCIIKeyStroke(keyCode: 25, needsShift: true),
        "0": ASCIIKeyStroke(keyCode: 29, needsShift: false),
        ")": ASCIIKeyStroke(keyCode: 29, needsShift: true),

        // Punctuation & whitespace
        " ": ASCIIKeyStroke(keyCode: 49, needsShift: false),
        "-": ASCIIKeyStroke(keyCode: 27, needsShift: false),
        "_": ASCIIKeyStroke(keyCode: 27, needsShift: true),
        "=": ASCIIKeyStroke(keyCode: 24, needsShift: false),
        "+": ASCIIKeyStroke(keyCode: 24, needsShift: true),
        "[": ASCIIKeyStroke(keyCode: 33, needsShift: false),
        "{": ASCIIKeyStroke(keyCode: 33, needsShift: true),
        "]": ASCIIKeyStroke(keyCode: 30, needsShift: false),
        "}": ASCIIKeyStroke(keyCode: 30, needsShift: true),
        "\\": ASCIIKeyStroke(keyCode: 42, needsShift: false),
        "|": ASCIIKeyStroke(keyCode: 42, needsShift: true),
        ";": ASCIIKeyStroke(keyCode: 41, needsShift: false),
        ":": ASCIIKeyStroke(keyCode: 41, needsShift: true),
        "'": ASCIIKeyStroke(keyCode: 39, needsShift: false),
        "\"": ASCIIKeyStroke(keyCode: 39, needsShift: true),
        ",": ASCIIKeyStroke(keyCode: 43, needsShift: false),
        "<": ASCIIKeyStroke(keyCode: 43, needsShift: true),
        ".": ASCIIKeyStroke(keyCode: 47, needsShift: false),
        ">": ASCIIKeyStroke(keyCode: 47, needsShift: true),
        "/": ASCIIKeyStroke(keyCode: 44, needsShift: false),
        "?": ASCIIKeyStroke(keyCode: 44, needsShift: true),
        "`": ASCIIKeyStroke(keyCode: 50, needsShift: false),
        "~": ASCIIKeyStroke(keyCode: 50, needsShift: true),
    ]
}
