import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import Rearrange
import QuillLanguages

public final class LineHighlighter: HighlightProviding {
    private var language: CodeLanguage = .plainText

    public init() {}

    @MainActor
    public func setUp(textView: TextView, codeLanguage: CodeLanguage) {
        language = codeLanguage
    }

    @MainActor
    public func applyEdit(
        textView: TextView,
        range: NSRange,
        delta: Int,
        completion: @escaping @MainActor (Result<IndexSet, Error>) -> Void
    ) {
        let length = max(0, range.length + delta)
        completion(.success(IndexSet(integersIn: NSRange(location: range.location, length: length))))
    }

    @MainActor
    public func queryHighlightsFor(
        textView: TextView,
        range: NSRange,
        completion: @escaping @MainActor (Result<[HighlightRange], Error>) -> Void
    ) {
        let source = textView.textStorage.string as NSString
        let lower = max(0, range.location)
        let upper = min(source.length, range.upperBound)
        guard upper > lower else {
            completion(.success([]))
            return
        }
        let blockRange = source.lineRange(for: NSRange(location: lower, length: upper - lower))
        let block = source.substring(with: blockRange) as NSString
        var highlights: [HighlightRange] = []
        var location = blockRange.location
        for line in block.components(separatedBy: "\n") {
            let length = (line as NSString).length
            if length > 0 {
                highlights.append(contentsOf: self.highlights(
                    in: line,
                    at: NSRange(location: location, length: length)
                ))
            }
            location += length + 1
        }
        completion(.success(highlights))
    }

    private func highlights(in line: String, at lineRange: NSRange) -> [HighlightRange] {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }

        switch language.id {
        case .ignore:
            guard trimmed.hasPrefix("#") else { return [] }
            return [HighlightRange(range: lineRange, capture: .comment)]
        case .dotenv:
            if trimmed.hasPrefix("#") {
                return [HighlightRange(range: lineRange, capture: .comment)]
            }
            return assignmentHighlights(in: line, at: lineRange, commentPrefix: "#")
        case .strings:
            if trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") || trimmed.hasPrefix("*/") {
                return [HighlightRange(range: lineRange, capture: .comment)]
            }
            return assignmentHighlights(in: line, at: lineRange, commentPrefix: "/*")
        default:
            if trimmed.hasPrefix("//") {
                return [HighlightRange(range: lineRange, capture: .comment)]
            }
            return assignmentHighlights(in: line, at: lineRange, commentPrefix: "//")
        }
    }

    private func assignmentHighlights(
        in line: String,
        at lineRange: NSRange,
        commentPrefix: String
    ) -> [HighlightRange] {
        let ns = line as NSString
        guard let separator = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { return [] }
        let key = String(line[line.startIndex..<separator])
        let indentation = key.prefix { $0 == " " || $0 == "\t" }.count
        let keyText = key.trimmingCharacters(in: .whitespaces)
        guard !keyText.isEmpty else { return [] }

        var highlights: [HighlightRange] = [
            HighlightRange(
                range: NSRange(location: lineRange.location + indentation, length: (keyText as NSString).length),
                capture: .property
            )
        ]

        let valueStart = line.distance(from: line.startIndex, to: separator) + 1
        let remainder = ns.substring(from: valueStart)
        let comment = (remainder as NSString).range(of: commentPrefix)
        let valueLength = comment.location == NSNotFound ? (remainder as NSString).length : comment.location

        if comment.location != NSNotFound {
            let commentStart = valueStart + comment.location
            highlights.append(HighlightRange(
                range: NSRange(location: lineRange.location + commentStart, length: ns.length - commentStart),
                capture: .comment
            ))
        }

        let valueText = ns.substring(with: NSRange(location: valueStart, length: valueLength))
        let valueLeading = valueText.prefix { $0 == " " || $0 == "\t" }.count
        let trimmedValue = valueText.trimmingCharacters(in: .whitespaces)
        guard !trimmedValue.isEmpty else { return highlights }

        let valueLocation = lineRange.location + valueStart + valueLeading
        highlights.append(HighlightRange(
            range: NSRange(location: valueLocation, length: (trimmedValue as NSString).length),
            capture: .string
        ))
        highlights.append(contentsOf: substitutions(in: trimmedValue, start: valueLocation))
        return highlights
    }

    private func substitutions(in value: String, start: Int) -> [HighlightRange] {
        guard let expression = try? NSRegularExpression(pattern: "\\$[({][A-Za-z0-9_]+[)}]") else { return [] }
        let length = (value as NSString).length
        return expression
            .matches(in: value, range: NSRange(location: 0, length: length))
            .map {
                HighlightRange(
                    range: NSRange(location: start + $0.range.location, length: $0.range.length),
                    capture: .variableBuiltin
                )
            }
    }
}
