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

    static func toggle(in text: String, selectedRanges: [NSRange]) -> [Edit] {
        let source = text as NSString
        var claimedLines: Set<Int> = []
        var edits: [Edit] = []

        for selectedRange in selectedRanges.sorted(by: { $0.location < $1.location }) {
            let length = source.length
            let location = min(max(0, selectedRange.location), length)
            let selectionLength = min(max(0, selectedRange.length), length - location)
            let block = source.lineRange(for: NSRange(location: location, length: selectionLength))
            guard block.length > 0 else { continue }

            let indented = Self.lines(in: block, of: source)
            let nonEmpty = indented.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            guard !nonEmpty.isEmpty else { continue }
            let allCommented = nonEmpty.allSatisfy { isCommented($0.text) }

            for line in indented where !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
                guard !claimedLines.contains(line.contentRange.location) else { continue }
                claimedLines.insert(line.contentRange.location)
                let updated = allCommented ? removingComment(from: line.text) : addingComment(to: line.text)
                guard updated != line.text else { continue }
                edits.append(Edit(range: line.contentRange, replacement: updated))
            }
        }

        return edits
    }

    static func carets(in text: String, selectedRanges: [NSRange], after edits: [Edit]) -> [NSRange] {
        let source = text as NSString
        return selectedRanges.map { selectedRange in
            let location = min(max(0, selectedRange.location), source.length)
            var caret = source.lineRange(for: NSRange(location: location, length: 0)).location
            for edit in edits where edit.range.upperBound <= caret {
                caret += (edit.replacement as NSString).length - edit.range.length
            }
            return NSRange(location: min(caret, source.length), length: 0)
        }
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

    private struct Line {
        let contentRange: NSRange
        let text: String
    }

    private static func lines(in block: NSRange, of source: NSString) -> [Line] {
        var result: [Line] = []
        var location = block.location
        let end = block.upperBound
        while location < end {
            let lineRange = source.lineRange(for: NSRange(location: location, length: 0))
            let contentLength = max(0, lineRange.length - trailingNewlineLength(in: source, lineRange: lineRange, end: end))
            let contentRange = NSRange(location: location, length: contentLength)
            result.append(Line(
                contentRange: contentRange,
                text: source.substring(with: contentRange)
            ))
            let next = lineRange.upperBound
            if next <= location { break }
            location = next
        }
        return result
    }

    private static func trailingNewlineLength(in source: NSString, lineRange: NSRange, end: Int) -> Int {
        let upperBound = min(lineRange.upperBound, end)
        guard upperBound > lineRange.location else { return 0 }
        var count = 0
        if upperBound - 1 >= lineRange.location, source.character(at: upperBound - 1) == 0x0A {
            count += 1
            if upperBound - 2 >= lineRange.location, source.character(at: upperBound - 2) == 0x0D {
                count += 1
            }
        }
        return count
    }
}
