import AppKit
import CodeEditTextView
import QuillLanguages

/// Bolds the markup keywords Xcode treats as `comment.doc.keyword` inside Swift documentation comments.
///
/// Tree-sitter hands back a documentation comment as one token, so the keywords inside it are found here and returned
/// as sub-ranges of the comment.
public final class DocCommentKeywordProvider: HighlightProviding {
    private static let keywordPattern = try? NSRegularExpression(
        pattern: "-[ \t]*(?:Parameters?|Returns|Throws)\\b"
    )
    private static let lineCommentPattern = try? NSRegularExpression(pattern: "(?m)^[ \\t]*///(?!/).*")
    private static let blockCommentPattern = try? NSRegularExpression(pattern: "/\\*\\*[\\s\\S]*?\\*/")
    private static let searchWindow = 4096

    private weak var textView: TextView?
    private var isSwift = false

    public init() { }

    public func setUp(textView: TextView, codeLanguage: CodeLanguage) {
        self.textView = textView
        self.isSwift = codeLanguage.id == .swift
    }

    public func applyEdit(
        textView: TextView,
        range: NSRange,
        delta: Int,
        completion: @escaping @MainActor (Result<IndexSet, Error>) -> Void
    ) {
        guard isSwift else {
            completion(.success(IndexSet()))
            return
        }
        let text = textView.string as NSString
        let location = min(max(0, range.location), text.length)
        let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
        completion(.success(IndexSet(integersIn: commentWindow(for: lineRange, in: text))))
    }

    public func queryHighlightsFor(
        textView: TextView,
        range: NSRange,
        completion: @escaping @MainActor (Result<[HighlightRange], Error>) -> Void
    ) {
        guard isSwift,
              let keywordPattern = Self.keywordPattern,
              let lineCommentPattern = Self.lineCommentPattern,
              let blockCommentPattern = Self.blockCommentPattern
        else {
            completion(.success([]))
            return
        }

        let text = textView.string as NSString
        guard text.length > 0 else {
            completion(.success([]))
            return
        }

        let window = commentWindow(for: range, in: text)
        guard window.length > 0, let substring = textView.textStorage.substring(from: window) else {
            completion(.success([]))
            return
        }

        let local = NSRange(location: 0, length: (substring as NSString).length)
        var ranges: [NSRange] = []

        for comment in Self.matches(of: lineCommentPattern, in: substring, range: local) {
            ranges.append(contentsOf: Self.keywordRanges(
                in: comment,
                text: substring,
                pattern: keywordPattern
            ))
        }

        for comment in Self.matches(of: blockCommentPattern, in: substring, range: local) {
            ranges.append(contentsOf: Self.keywordRanges(
                in: comment,
                text: substring,
                pattern: keywordPattern
            ))
        }

        let highlights = ranges
            .map { NSRange(location: $0.location + window.location, length: $0.length) }
            .compactMap { NSIntersectionRange($0, range).nonEmpty }
            .sorted { $0.location < $1.location }
            .map { HighlightRange(range: $0, capture: .docKeyword) }

        completion(.success(highlights))
    }

    private func commentWindow(for range: NSRange, in text: NSString) -> NSRange {
        var window = text.lineRange(for: range)

        let backStart = max(0, window.location - Self.searchWindow)
        let backRange = NSRange(location: backStart, length: window.location - backStart)
        if backRange.length > 0 {
            let before = text.substring(with: backRange) as NSString
            let open = before.range(of: "/**", options: .backwards)
            let close = before.range(of: "*/", options: .backwards)
            if open.location != NSNotFound,
               close.location == NSNotFound || open.location > close.location {
                window = NSRange(
                    location: backRange.location + open.location,
                    length: window.max - (backRange.location + open.location)
                )
            }
        }

        let forwardLength = min(Self.searchWindow, text.length - window.max)
        if forwardLength > 0 {
            let after = text.substring(with: NSRange(location: window.max, length: forwardLength)) as NSString
            let open = after.range(of: "/**")
            let close = after.range(of: "*/")
            if close.location != NSNotFound, open.location == NSNotFound || close.location < open.location {
                window.length = window.max + close.location + close.length - window.location
            }
        }

        return window
    }

    private static func matches(of pattern: NSRegularExpression, in text: String, range: NSRange) -> [NSRange] {
        pattern.matches(in: text, range: range).map(\.range)
    }

    private static func keywordRanges(
        in comment: NSRange,
        text: String,
        pattern: NSRegularExpression
    ) -> [NSRange] {
        pattern.matches(in: text, range: comment).map(\.range)
    }
}

private extension NSRange {
    var nonEmpty: NSRange? {
        length > 0 ? self : nil
    }
}
