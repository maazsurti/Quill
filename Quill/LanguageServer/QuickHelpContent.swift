import AppKit
import CodeEditSourceEditor
import LanguageServerProtocol

struct QuickHelpPresentation {
    let attributed: NSAttributedString
    let size: NSSize
    let scrolls: Bool
}

enum QuickHelpBlock {
    case declaration(String)
    case code(String)
    case paragraph(String)
    case heading(String)
    case list(ordered: Bool, items: [String])
    case parameters([(name: String, detail: String)])
    case field(title: String, text: String)
    case spacer
}

enum QuickHelpParser {
    static func blocks(from markdown: String) -> [QuickHelpBlock] {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [QuickHelpBlock] = []
        var hasDeclaration = false
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }
            if trimmed.hasPrefix("```") {
                index += 1
                var code: [String] = []
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                if index < lines.count {
                    index += 1
                }
                let text = code.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    if hasDeclaration {
                        blocks.append(.code(text))
                    } else {
                        blocks.append(.declaration(text))
                        hasDeclaration = true
                    }
                }
                continue
            }
            if indentWidth(line) >= 4,
               index == 0 || lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                var raw: [String] = []
                var blanks = 0
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                        blanks += 1
                        index += 1
                        continue
                    }
                    guard indentWidth(candidate) >= 4 else { break }
                    if !raw.isEmpty, blanks > 0 {
                        raw.append(contentsOf: Array(repeating: "", count: blanks))
                    }
                    blanks = 0
                    raw.append(candidate)
                    index += 1
                }
                let margin = raw
                    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    .map(indentWidth)
                    .min() ?? 4
                let text = raw.map { dropIndent($0, margin) }.joined(separator: "\n")
                if !text.isEmpty {
                    if !hasDeclaration, looksLikeDeclaration(text) {
                        blocks.append(.declaration(text))
                        hasDeclaration = true
                    } else {
                        blocks.append(.code(text))
                    }
                }
                continue
            }
            if trimmed == "---" {
                blocks.append(.spacer)
                hasDeclaration = false
                index += 1
                continue
            }
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty, title.lowercased() != "multiple results" {
                    blocks.append(.heading(title))
                }
                index += 1
                continue
            }
            if let field = doccField(trimmed) {
                if field.parameters {
                    let baseIndent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                    index += 1
                    var parameters: [(name: String, detail: String)] = []
                    while index < lines.count {
                        let raw = lines[index]
                        let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
                        let item = raw.trimmingCharacters(in: .whitespaces)
                        guard indent > baseIndent, item.hasPrefix("- ") || item.hasPrefix("* ") else { break }
                        let content = String(item.dropFirst(2))
                        let colon = content.firstIndex(of: ":")
                        var name = ""
                        var detail = ""
                        if let colon {
                            name = content[..<colon].trimmingCharacters(in: .whitespaces)
                            detail = content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        }
                        index += 1
                        if !name.isEmpty {
                            detail = continuation(lines, index: &index, from: detail)
                            parameters.append((name, detail))
                        }
                    }
                    if !parameters.isEmpty {
                        blocks.append(.parameters(parameters))
                    }
                    continue
                }
                if field.title.lowercased().hasPrefix("parameter ") {
                    var parameters: [(name: String, detail: String)] = []
                    func add(_ title: String, _ detail: String) {
                        let name = title.dropFirst("parameter ".count).trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty {
                            parameters.append((name, detail))
                        }
                    }
                    index += 1
                    add(field.title, continuation(lines, index: &index, from: field.text))
                    while index < lines.count {
                        let raw = lines[index].trimmingCharacters(in: .whitespaces)
                        guard raw.hasPrefix("- ") || raw.hasPrefix("* "),
                              let colon = raw.firstIndex(of: ":") else { break }
                        let content = raw.dropFirst(2)
                        guard content.lowercased().hasPrefix("parameter ") else { break }
                        var name = String(content[..<colon]).trimmingCharacters(in: .whitespaces)
                        if name.lowercased().hasPrefix("parameter ") {
                            name = String(name.dropFirst("parameter ".count)).trimmingCharacters(in: .whitespaces)
                        }
                        var detail = content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        index += 1
                        if !name.isEmpty {
                            detail = continuation(lines, index: &index, from: detail)
                            parameters.append((name, detail))
                        }
                    }
                    if !parameters.isEmpty {
                        blocks.append(.parameters(parameters))
                    }
                    continue
                }
                index += 1
                let detail = continuation(lines, index: &index, from: field.text)
                if !detail.isEmpty {
                    blocks.append(.field(title: field.title, text: detail))
                }
                continue
            }
            if let list = listStart(trimmed) {
                let baseIndent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                var items: [String] = []
                let ordered = list.ordered
                while index < lines.count {
                    let raw = lines[index]
                    let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
                    let item = raw.trimmingCharacters(in: .whitespaces)
                    guard indent >= baseIndent, let start = listStart(item), start.ordered == ordered else { break }
                    var text = start.text
                    index += 1
                    while index < lines.count {
                        let continuation = lines[index]
                        let continuationIndent = continuation.prefix(while: { $0 == " " || $0 == "\t" }).count
                        let continuationText = continuation.trimmingCharacters(in: .whitespaces)
                        guard !continuationText.isEmpty,
                              continuationIndent > baseIndent,
                              !continuationText.hasPrefix("- "),
                              !continuationText.hasPrefix("* "),
                              !continuationText.hasPrefix("#"),
                              !continuationText.hasPrefix("```"),
                              listStart(continuationText) == nil else { break }
                        text += " " + continuationText
                        index += 1
                    }
                    items.append(text)
                }
                if !items.isEmpty {
                    blocks.append(.list(ordered: ordered, items: items))
                }
                continue
            }
            var paragraph = [trimmed]
            index += 1
            while index < lines.count {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("#") || listStart(next) != nil || next.hasPrefix("```") || next == "---" || doccField(next) != nil {
                    break
                }
                paragraph.append(next)
                index += 1
            }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
        }

        if !hasDeclaration,
           let position = blocks.firstIndex(where: { if case .paragraph = $0 { return true }; return false }),
           case .paragraph(let text) = blocks[position],
           looksLikeDeclaration(text) {
            blocks[position] = .declaration(text)
        }
        return blocks
    }

    private static func continuation(_ lines: [String], index: inout Int, from text: String) -> String {
        var detail = text
        while index < lines.count {
            let next = lines[index].trimmingCharacters(in: .whitespaces)
            if next.isEmpty || next.hasPrefix("#") || next.hasPrefix("```") || next == "---"
                || listStart(next) != nil || doccField(next) != nil {
                break
            }
            detail = detail.isEmpty ? next : detail + " " + next
            index += 1
        }
        return detail
    }

    private static func indentWidth(_ line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4
            } else {
                break
            }
        }
        return width
    }

    private static func dropIndent(_ line: String, _ width: Int) -> String {
        var remaining = width
        var index = line.startIndex
        while index < line.endIndex, remaining > 0 {
            let character = line[index]
            if character == " " {
                remaining -= 1
            } else if character == "\t" {
                remaining -= 4
            } else {
                break
            }
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private static func listStart(_ line: String) -> (ordered: Bool, text: String)? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return (false, String(line.dropFirst(2)))
        }
        var digits = 0
        for character in line {
            if character.isNumber {
                digits += 1
            } else {
                break
            }
        }
        guard digits > 0, digits <= 3 else { return nil }
        let rest = line.dropFirst(digits)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (true, String(rest.dropFirst(2)))
    }

    private static func doccField(_ line: String) -> (title: String, text: String, parameters: Bool)? {
        guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
        let content = String(line.dropFirst(2))
        guard let colon = content.firstIndex(of: ":") else { return nil }
        let title = content[..<colon].trimmingCharacters(in: .whitespaces)
        let text = content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        let lowercased = title.lowercased()
        guard tags.contains(lowercased) || lowercased.hasPrefix("parameter ") else { return nil }
        return (title, text, lowercased == "parameters")
    }

    private static let tags: Set<String> = [
        "parameters", "returns", "throws", "note", "warning", "important", "seealso",
        "precondition", "postcondition", "requires", "complexity", "invariant", "mutating", "discussion"
    ]

    private static func looksLikeDeclaration(_ text: String) -> Bool {
        let prefixes = [
            "func ", "struct ", "class ", "enum ", "protocol ", "extension ", "actor ",
            "var ", "let ", "init(", "subscript", "typealias ", "public ", "private ",
            "internal ", "open ", "static ", "final ", "case ", "operator ", "macro "
        ]
        return prefixes.contains { text.hasPrefix($0) }
    }
}

@MainActor
enum QuickHelpRenderer {
    private static let maxWidth: CGFloat = 560
    private static let minWidth: CGFloat = 240
    private static let maxHeight: CGFloat = 440
    static let inset: CGFloat = 14
    static let codeInset: CGFloat = 8
    static let containerInset: CGFloat = inset - codeInset
    private static let bodySize: CGFloat = 12
    private static let codeSize: CGFloat = 12

    static func presentation(for markdown: String, controller: TextViewController) -> QuickHelpPresentation? {
        presentation(for: markdown, theme: controller)
    }

    static func presentation(for markdown: String, theme: TextViewController? = nil) -> QuickHelpPresentation? {
        let blocks = QuickHelpParser.blocks(from: markdown)
        guard blocks.contains(where: { block in
            switch block {
            case .declaration, .paragraph, .parameters, .field: return true
            default: return false
            }
        }) else { return nil }

        let content = attributed(blocks: blocks, controller: theme)
        let widest = content.boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).width
        let width = min(maxWidth, max(minWidth, ceil(widest) + inset * 2 + 4))
        let textWidth = width - inset * 2
        let height = measuredHeight(of: content, width: textWidth) + inset * 2
        let size = NSSize(width: width, height: ceil(min(height, maxHeight)))
        return QuickHelpPresentation(attributed: content, size: size, scrolls: height > maxHeight)
    }

    private static func attributed(blocks: [QuickHelpBlock], controller: TextViewController?) -> NSAttributedString {
        let output = NSMutableAttributedString()

        func append(_ block: NSAttributedString) {
            if output.length > 0 {
                let attributes = output.attributes(at: output.length - 1, effectiveRange: nil)
                output.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            output.append(block)
        }

        for block in blocks {
            switch block {
            case .declaration(let code):
                append(codeBlock(code, controller: controller, spacing: 8))
            case .code(let code):
                append(codeBlock(code, controller: controller, spacing: 8))
            case .paragraph(let markdown):
                append(paragraph(inline(markdown), spacing: 7))
            case .heading(let title):
                append(heading(display(title), spacing: 4, before: output.length > 0 ? 8 : 0))
            case .list(let ordered, let items):
                append(list(items, ordered: ordered))
            case .parameters(let parameters):
                append(parameterRows(parameters))
            case .field(let title, let text):
                append(heading(display(title), spacing: 3, before: output.length > 0 ? 8 : 0))
                append(paragraph(inline(text), spacing: 7))
            case .spacer:
                append(spacer())
            }
        }
        return output
    }

    private static func display(_ title: String) -> String {
        title == "SeeAlso" ? "See Also" : title
    }

    private static func codeFont(weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: codeSize, weight: weight)
    }

    private static func codeBlock(_ code: String, controller: TextViewController?, spacing: CGFloat) -> NSAttributedString {
        let result = highlight(code, controller: controller)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 0
        style.lineBreakMode = .byWordWrapping
        style.headIndent = 0
        style.firstLineHeadIndent = 0
        let whole = NSRange(location: 0, length: result.length)
        result.addAttributes([
            .paragraphStyle: style,
            .quickHelpCodeBlock: NSColor.labelColor.withAlphaComponent(0.06)
        ], range: whole)
        let last = (result.string as NSString).paragraphRange(for: NSRange(location: max(result.length - 1, 0), length: 0))
        let closing = style.mutableCopy() as! NSMutableParagraphStyle
        closing.paragraphSpacing = spacing
        result.addAttribute(.paragraphStyle, value: closing, range: last)
        return result
    }

    private static func highlight(_ code: String, controller: TextViewController?) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let characters = Array(code)
        var index = 0

        func append(_ text: String, _ capture: CaptureName?) {
            guard !text.isEmpty else { return }
            var attributes = controller?.attributesFor(capture) ?? [:]
            attributes[.font] = codeFont()
            attributes[.kern] = 0
            attributes.removeValue(forKey: .paragraphStyle)
            attributes.removeValue(forKey: .backgroundColor)
            if attributes[.foregroundColor] == nil {
                attributes[.foregroundColor] = NSColor.labelColor
            }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }

        while index < characters.count {
            let character = characters[index]
            if character == "/", index + 1 < characters.count, characters[index + 1] == "/" {
                let start = index
                while index < characters.count, characters[index] != "\n" {
                    index += 1
                }
                append(String(characters[start..<index]), .comment)
                continue
            }
            if character == "/", index + 1 < characters.count, characters[index + 1] == "*" {
                let start = index
                index += 2
                while index + 1 < characters.count, !(characters[index] == "*" && characters[index + 1] == "/") {
                    index += 1
                }
                index = min(characters.count, index + 2)
                append(String(characters[start..<index]), .comment)
                continue
            }
            if character == "\"" {
                let start = index
                index += 1
                while index < characters.count {
                    if characters[index] == "\\" {
                        index += 2
                        continue
                    }
                    if characters[index] == "\"" {
                        index += 1
                        break
                    }
                    index += 1
                }
                append(String(characters[start..<min(index, characters.count)]), .string)
                continue
            }
            if character == "@", index + 1 < characters.count, characters[index + 1].isLetter {
                let start = index
                index += 1
                while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "_" {
                    index += 1
                }
                append(String(characters[start..<index]), .keyword)
                continue
            }
            if character.isNumber {
                let start = index
                while index < characters.count, characters[index].isNumber || characters[index].isHexDigit || characters[index] == "." || characters[index] == "_" {
                    index += 1
                }
                append(String(characters[start..<index]), .number)
                continue
            }
            if character.isLetter || character == "_" {
                let start = index
                while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "_" {
                    index += 1
                }
                let word = String(characters[start..<index])
                if swiftKeywords.contains(word) {
                    append(word, .keyword)
                } else if word.first?.isUppercase == true {
                    append(word, .type)
                } else {
                    var next = index
                    while next < characters.count, characters[next].isWhitespace {
                        next += 1
                    }
                    let isCall = next < characters.count && characters[next] == "("
                    append(word, isCall ? .function : .variable)
                }
                continue
            }
            append(String(character), nil)
            index += 1
        }
        return result
    }

    private static func inline(_ markdown: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let attributed = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        let output = NSMutableAttributedString()
        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }
            let intent = run.inlinePresentationIntent
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: bodySize),
                .foregroundColor: NSColor.labelColor
            ]
            if intent?.contains(.code) == true {
                attributes[.font] = codeFont()
                attributes[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.06)
            } else if intent?.contains(.stronglyEmphasized) == true {
                attributes[.font] = NSFont.systemFont(ofSize: bodySize, weight: .semibold)
            } else if intent?.contains(.emphasized) == true {
                attributes[.font] = NSFontManager.shared.convert(
                    NSFont.systemFont(ofSize: bodySize),
                    toHaveTrait: .italicFontMask
                )
            }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor.linkColor
            }
            output.append(NSAttributedString(string: text, attributes: attributes))
        }
        return output
    }

    private static func paragraph(_ content: NSAttributedString, spacing: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: content)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = spacing
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func heading(_ title: String, spacing: CGFloat, before: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: bodySize, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ])
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = spacing
        style.paragraphSpacingBefore = before
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func list(_ items: [String], ordered: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = 5
        style.headIndent = 16
        style.tabStops = [NSTextTab(textAlignment: .left, location: 16)]
        for (index, item) in items.enumerated() {
            if index > 0 {
                let attributes = result.attributes(at: result.length - 1, effectiveRange: nil)
                result.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            let marker = ordered ? "\(index + 1)." : "\u{2022}"
            let markerAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: bodySize - 0.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            result.append(NSAttributedString(string: marker + "\t", attributes: markerAttributes))
            result.append(inline(item))
        }
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func parameterRows(_ parameters: [(name: String, detail: String)]) -> NSAttributedString {
        let font = codeFont(weight: .semibold)
        let widest = parameters.map { ($0.name as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let column = min(148, max(72, ceil(widest) + 16))
        let result = NSMutableAttributedString()
        result.append(heading("Parameters", spacing: 5, before: 8))
        for (index, parameter) in parameters.enumerated() {
            let attributes = result.attributes(at: result.length - 1, effectiveRange: nil)
            result.append(NSAttributedString(string: "\n", attributes: attributes))
            let spacing: CGFloat = index == parameters.count - 1 ? 7 : 3
            let row = NSMutableAttributedString(string: parameter.name, attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor
            ])
            row.append(NSAttributedString(string: "\t"))
            row.append(inline(parameter.detail))
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2.5
            style.paragraphSpacing = spacing
            style.headIndent = column
            style.tabStops = [NSTextTab(textAlignment: .left, location: column)]
            row.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: row.length))
            result.append(row)
        }
        return result
    }

    private static func spacer() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 1
        style.maximumLineHeight = 1
        style.paragraphSpacing = 6
        return NSAttributedString(string: " ", attributes: [
            .font: NSFont.systemFont(ofSize: 1),
            .paragraphStyle: style
        ])
    }

    private static func measuredHeight(of content: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: content)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import",
        "init", "inout", "internal", "let", "open", "operator", "private", "precedencegroup",
        "protocol", "public", "rethrows", "static", "struct", "subscript", "typealias", "var",
        "break", "case", "catch", "continue", "default", "defer", "do", "else", "fallthrough",
        "for", "guard", "if", "in", "repeat", "return", "throw", "switch", "where", "while",
        "as", "false", "is", "nil", "self", "Self", "super", "throws", "true", "try", "async",
        "await", "actor", "some", "any", "nonisolated", "isolated", "consuming", "borrowing",
        "mutating", "override", "final", "lazy", "weak", "unowned", "required", "convenience",
        "dynamic", "indirect", "package", "macro", "get", "set", "willSet", "didSet"
    ]
}

final class QuickHelpContentController: NSViewController {
    private let presentation: QuickHelpPresentation

    init(presentation: QuickHelpPresentation) {
        self.presentation = presentation
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = presentation.size
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func loadView() {
        let size = presentation.size
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.autoresizingMask = [.width, .height]
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityIdentifier("quickHelp")

        let scrollView = NSScrollView(frame: root.bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = presentation.scrolls
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = presentation.scrolls ? .automatic : .none

        let textView = QuickHelpTextView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: QuickHelpRenderer.inset, height: QuickHelpRenderer.inset)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: size.width - QuickHelpRenderer.inset * 2,
            height: .greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textStorage?.setAttributedString(presentation.attributed)
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .cursor: NSCursor.pointingHand
        ]
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? size.height
        textView.frame = NSRect(
            x: 0,
            y: 0,
            width: size.width,
            height: max(size.height, ceil(used) + QuickHelpRenderer.inset * 2)
        )

        scrollView.documentView = textView
        root.addSubview(scrollView)
        view = root
    }
}

final class QuickHelpTextView: NSTextView {
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layoutManager, let textContainer else { return }
        var blocks: [NSRange] = []
        storage.enumerateAttribute(
            .quickHelpCodeBlock,
            in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            guard value is NSColor else { return }
            if let last = blocks.last, NSMaxRange(last) == range.location {
                blocks[blocks.count - 1] = NSUnionRange(last, range)
            } else {
                blocks.append(range)
            }
        }
        let origin = textContainerOrigin
        let boxWidth = textContainer.size.width + QuickHelpRenderer.codeInset * 2
        let boxRadius = max(0, containerCornerRadius - QuickHelpRenderer.containerInset)
        for range in blocks {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var top: CGFloat?
            var bottom: CGFloat?
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
                top = min(top ?? usedRect.minY, usedRect.minY)
                bottom = max(bottom ?? usedRect.maxY, usedRect.maxY)
            }
            guard let top, let bottom else { continue }
            let color = storage.attribute(.quickHelpCodeBlock, at: range.location, effectiveRange: nil) as? NSColor
            color?.setFill()
            let box = NSRect(
                x: origin.x - QuickHelpRenderer.codeInset,
                y: origin.y + top - QuickHelpRenderer.codeInset,
                width: boxWidth,
                height: bottom - top + QuickHelpRenderer.codeInset * 2
            )
            NSBezierPath(roundedRect: box, xRadius: boxRadius, yRadius: boxRadius).fill()
        }
    }

    @available(macOS 27.0, *)
    override var cornerConfiguration: NSViewCornerConfiguration? {
        .corners(radius: .containerConcentric)
    }

    private var containerCornerRadius: CGFloat {
        if #available(macOS 27.0, *), let radii = effectiveCornerRadii {
            return min(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight)
        }
        var candidate: NSView? = superview
        while let current = candidate {
            if let radius = current.layer?.cornerRadius, radius > 0 {
                return radius
            }
            candidate = current.superview
        }
        return 0
    }
}

extension NSAttributedString.Key {
    static let quickHelpCodeBlock = NSAttributedString.Key("Quill.quickHelpCodeBlock")
}
