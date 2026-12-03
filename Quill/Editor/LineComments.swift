import Foundation

enum LineComments {
    struct Edit: Equatable {
        let range: NSRange
        let replacement: String
    }

    static func toggle(in text: String, selectedRange: NSRange) -> Edit? {
        let source = text as NSString
        let length = source.length
        let location = min(selectedRange.location, length)
        let selectionLength = min(selectedRange.length, length - location)
        let lineRange = source.lineRange(for: NSRange(location: location, length: selectionLength))
        let block = source.substring(with: lineRange) as NSString
        guard block.length > 0 else { return nil }

        let lines = block.components(separatedBy: "\n")
        let contentLines = lines.dropLast(lines.count > 1 && lines.last == "" ? 1 : 0)
        let nonEmpty = contentLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return nil }

        let allCommented = nonEmpty.allSatisfy { isCommented($0) }
        let updated = lines.map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
            return allCommented ? removingComment(from: line) : addingComment(to: line)
        }
        let replacement = updated.joined(separator: "\n")
        guard replacement != block as String else { return nil }
        return Edit(range: lineRange, replacement: replacement)
    }

    static func isCommented(_ line: String) -> Bool {
        let rest = line.drop { $0 == " " || $0 == "\t" }
        return rest.hasPrefix("//")
    }

    static func addingComment(to line: String) -> String {
        let indentation = line.prefix { $0 == " " || $0 == "\t" }
        let rest = line.dropFirst(indentation.count)
        return indentation + "// " + rest
    }

    static func removingComment(from line: String) -> String {
        let indentation = line.prefix { $0 == " " || $0 == "\t" }
        var rest = line.dropFirst(indentation.count)
        guard rest.hasPrefix("//") else { return line }
        rest = rest.dropFirst(2)
        if rest.hasPrefix(" ") { rest = rest.dropFirst(1) }
        return String(indentation) + rest
    }
}
