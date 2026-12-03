import AppKit

enum SyntaxHighlighter {
    private struct Rule {
        let expression: NSRegularExpression
        let color: NSColor
    }

    private static let keywords: Set<String> = [
        "actor", "any", "as", "associatedtype", "async", "await", "borrowing", "break", "case",
        "catch", "class", "consuming", "continue", "convenience", "default", "defer", "deinit",
        "didSet", "do", "dynamic", "else", "enum", "extension", "fallthrough", "false",
        "fileprivate", "final", "for", "func", "get", "guard", "if", "import", "in", "indirect",
        "init", "inout", "internal", "is", "isolated", "lazy", "let", "macro", "mutating", "nil",
        "nonisolated", "nonmutating", "open", "operator", "override", "owning", "package",
        "precedencegroup", "private", "protocol", "public", "repeat", "required", "rethrows",
        "return", "self", "Self", "set", "some", "static", "struct", "subscript", "super",
        "switch", "throw", "throws", "true", "try", "typealias", "var", "weak", "where", "while",
        "willSet",
    ]

    private static let commentRules: [Rule] = [
        rule("//[^\n]*", .systemGreen),
        rule("/\\*(?:[\\s\\S])*?\\*/", .systemGreen),
    ]

    private static let stringRules: [Rule] = [
        rule("\"\"\"[\\s\\S]*?\"\"\"", .systemRed),
        rule("\"(?:\\\\.|[^\"\\\\\\n])*\"", .systemRed),
    ]

    private static let plainRules: [Rule] = [
        rule("\\b\\d[\\d_]*(?:\\.\\d+)?\\b", .systemPurple),
        rule("@[A-Za-z_][A-Za-z0-9_]*", .systemOrange),
        rule("#[A-Za-z_][A-Za-z0-9_]*", .systemOrange),
        rule("\\b[A-Z][A-Za-z0-9_]*\\b", .systemTeal),
    ]

    private static let identifierExpression: NSRegularExpression = {
        try! NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b", options: [])
    }()

    private static func rule(_ pattern: String, _ color: NSColor) -> Rule {
        let expression = try! NSRegularExpression(pattern: pattern, options: [])
        return Rule(expression: expression, color: color)
    }

    @MainActor
    static func highlightAll(in textView: NSTextView, isSwift: Bool) {
        guard let storage = textView.textStorage else { return }
        highlight(range: NSRange(location: 0, length: storage.length), in: textView, isSwift: isSwift)
    }

    @MainActor
    static func highlightEditedRange(in textView: NSTextView, isSwift: Bool) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        let selected = textView.selectedRange()
        let paragraph = text.paragraphRange(
            for: NSRange(location: min(selected.location, text.length), length: 0)
        )
        if isSwift && text.substring(with: paragraph).contains("\"\"\"") {
            highlightAll(in: textView, isSwift: true)
        } else {
            highlight(range: paragraph, in: textView, isSwift: isSwift)
        }
    }

    @MainActor
    private static func highlight(range: NSRange, in textView: NSTextView, isSwift: Bool) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string as NSString
        guard text.length > 0 else { return }

        let location = min(max(0, range.location), text.length)
        let clamped = NSRange(location: location, length: min(range.length, text.length - location))
        guard clamped.length > 0 else { return }

        storage.addAttributes(
            [.foregroundColor: NSColor.labelColor, .font: textView.font ?? CodeFont.font(size: EditorFontSize.defaultEditor)],
            range: clamped
        )

        guard isSwift else { return }

        for rule in plainRules {
            apply(rule, range: clamped, text: text, storage: storage)
        }

        for match in identifierExpression.matches(in: text as String, range: clamped) {
            guard keywords.contains(text.substring(with: match.range)) else { continue }
            storage.addAttribute(.foregroundColor, value: NSColor.systemPink, range: match.range)
        }

        for rule in stringRules + commentRules {
            apply(rule, range: clamped, text: text, storage: storage)
        }
    }

    @MainActor
    private static func apply(_ rule: Rule, range: NSRange, text: NSString, storage: NSTextStorage) {
        for match in rule.expression.matches(in: text as String, range: range) {
            storage.addAttribute(.foregroundColor, value: rule.color, range: match.range)
        }
    }
}
