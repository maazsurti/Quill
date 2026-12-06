import Foundation

struct ParsedSnippet {
    struct Placeholder {
        let range: NSRange
        let index: Int
        let value: String
    }

    let text: String
    let placeholders: [Placeholder]
}

enum SnippetParser {
    static func parse(_ snippet: String) -> ParsedSnippet {
        var parser = Parser(snippet)
        parser.parseInto(until: nil)
        let text = parser.text
        let nsText = text as NSString
        let placeholders = parser.placeholders.map { placeholder in
            ParsedSnippet.Placeholder(
                range: placeholder.range,
                index: placeholder.index,
                value: NSMaxRange(placeholder.range) <= nsText.length
                    ? nsText.substring(with: placeholder.range)
                    : ""
            )
        }
        return ParsedSnippet(text: text, placeholders: placeholders)
    }

    private struct RawPlaceholder {
        var range: NSRange
        var index: Int
    }

    private struct Parser {
        private let characters: [Character]
        private var position = 0
        private(set) var text = ""
        private(set) var placeholders: [RawPlaceholder] = []

        init(_ snippet: String) {
            characters = Array(snippet)
        }

        private var offset: Int { text.utf16.count }

        mutating func parseInto(until terminator: Character?) {
            while position < characters.count {
                let character = characters[position]
                if let terminator, character == terminator {
                    position += 1
                    return
                }
                if character == "\\" {
                    if position + 1 < characters.count {
                        let next = characters[position + 1]
                        if next == "$" || next == "}" || next == "\\" {
                            append(next)
                            position += 2
                            continue
                        }
                    }
                    append(character)
                    position += 1
                    continue
                }
                if character == "$" {
                    parseDollar()
                    continue
                }
                append(character)
                position += 1
            }
        }

        private mutating func parseDollar() {
            let next = position + 1
            guard next < characters.count else {
                append("$")
                position += 1
                return
            }

            let character = characters[next]
            if character.isNumber {
                position = next
                let number = readNumber()
                if number > 0 {
                    placeholders.append(RawPlaceholder(range: NSRange(location: offset, length: 0), index: number))
                }
                return
            }

            if character == "{" {
                parseBraced()
                return
            }

            if isVariableStart(character) {
                position = next
                _ = readVariable()
                return
            }

            append("$")
            position += 1
        }

        private mutating func parseBraced() {
            var cursor = position + 2
            guard cursor < characters.count else {
                append("$")
                position += 1
                return
            }

            if isVariableStart(characters[cursor]) {
                position = cursor
                _ = readVariable()
                return
            }

            guard characters[cursor].isNumber else {
                append("$")
                position += 1
                return
            }

            let index = readNumberFrom(&cursor)
            guard cursor < characters.count else {
                position = cursor
                return
            }

            switch characters[cursor] {
            case "}":
                position = cursor + 1
                if index > 0 {
                    placeholders.append(RawPlaceholder(range: NSRange(location: offset, length: 0), index: index))
                }
            case ":":
                let start = offset
                position = cursor + 1
                parseInto(until: "}")
                if index > 0 {
                    placeholders.insert(
                        RawPlaceholder(
                            range: NSRange(location: start, length: offset - start),
                            index: index
                        ),
                        at: 0
                    )
                }
            case "|":
                let start = offset
                position = cursor + 1
                readChoice()
                if index > 0 {
                    placeholders.insert(
                        RawPlaceholder(
                            range: NSRange(location: start, length: offset - start),
                            index: index
                        ),
                        at: 0
                    )
                }
            default:
                position = cursor
            }
        }

        private mutating func readChoice() {
            var isFirst = true
            while position < characters.count {
                let character = characters[position]
                if character == "|" {
                    position += 1
                    if position < characters.count, characters[position] == "}" {
                        position += 1
                    }
                    return
                }
                if character == "," {
                    isFirst = false
                    position += 1
                    continue
                }
                if isFirst {
                    append(character)
                }
                position += 1
            }
        }

        private mutating func readNumber() -> Int {
            var value = 0
            while position < characters.count, let digit = characters[position].wholeNumberValue {
                value = value * 10 + digit
                position += 1
            }
            return value
        }

        private mutating func readNumberFrom(_ cursor: inout Int) -> Int {
            var value = 0
            while cursor < characters.count, let digit = characters[cursor].wholeNumberValue {
                value = value * 10 + digit
                cursor += 1
            }
            return value
        }

        private mutating func readVariable() -> String {
            var name = ""
            while position < characters.count {
                let character = characters[position]
                if character == "}" {
                    position += 1
                    return name
                }
                if isVariableCharacter(character) {
                    name.append(character)
                    position += 1
                    continue
                }
                return name
            }
            return name
        }

        private func isVariableStart(_ character: Character) -> Bool {
            character.isLetter || character == "_"
        }

        private func isVariableCharacter(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "_"
        }

        private mutating func append(_ character: Character) {
            text.append(character)
        }
    }
}
