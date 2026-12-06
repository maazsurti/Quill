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
    case list([String])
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
                        if let colon = content.firstIndex(of: ":") {
                            let name = content[..<colon].trimmingCharacters(in: .whitespaces)
                            let detail = content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            if !name.isEmpty {
                                parameters.append((name, detail))
                            }
                        }
                        index += 1
                    }
                    if !parameters.isEmpty {
                        blocks.append(.parameters(parameters))
                    }
                    continue
                }
                if field.title.lowercased().hasPrefix("parameter ") {
                    index += 1
                    let name = field.title.dropFirst("Parameter ".count).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        blocks.append(.parameters([(name, field.text)]))
                    }
                    continue
                }
                index += 1
                var detail = field.text
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    if next.isEmpty || next.hasPrefix("- ") || next.hasPrefix("* ") || next.hasPrefix("#") || next.hasPrefix("```") {
                        break
                    }
                    detail += detail.isEmpty ? next : " " + next
                    index += 1
                }
                if !detail.isEmpty {
                    blocks.append(.field(title: field.title, text: detail))
                }
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard item.hasPrefix("- ") || item.hasPrefix("* ") else { break }
                    items.append(String(item.dropFirst(2)))
                    index += 1
                }
                if !items.isEmpty {
                    blocks.append(.list(items))
                }
                continue
            }
            var paragraph = [trimmed]
            index += 1
            while index < lines.count {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("#") || next.hasPrefix("- ") || next.hasPrefix("* ") || next.hasPrefix("```") || next == "---" {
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
    private static let minWidth: CGFloat = 220
    private static let maxHeight: CGFloat = 440
    static let inset: CGFloat = 12
    private static let bodySize: CGFloat = 12

    static func presentation(for markdown: String, controller: TextViewController) -> QuickHelpPresentation? {
        let blocks = QuickHelpParser.blocks(from: markdown)
        guard blocks.contains(where: { block in
            switch block {
            case .declaration, .paragraph, .parameters, .field: return true
            default: return false
            }
        }) else { return nil }

        let content = attributed(blocks: blocks, controller: controller)
        let widest = content.boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).width
        let width = min(maxWidth, max(minWidth, ceil(widest) + inset * 2 + 2))
        let textWidth = width - inset * 2
        let height = measuredHeight(of: content, width: textWidth) + inset * 2
        let size = NSSize(width: width, height: ceil(min(height, maxHeight)))
        return QuickHelpPresentation(attributed: content, size: size, scrolls: height > maxHeight)
    }

    private static func attributed(blocks: [QuickHelpBlock], controller: TextViewController) -> NSAttributedString {
        let output = NSMutableAttributedString()

        func append(_ string: NSAttributedString) {
            if output.length > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
            output.append(string)
        }

        for block in blocks {
            switch block {
            case .declaration(let code):
                append(codeBlock(code, controller: controller, spacing: 8))
            case .code(let code):
                append(codeBlock(code, controller: controller, spacing: 8))
            case .paragraph(let markdown):
                append(paragraph(inline(markdown), spacing: 6))
            case .heading(let title):
                append(heading(title, spacing: 8))
            case .list(let items):
                append(list(items))
            case .parameters(let parameters):
                append(heading("Parameters", spacing: 4))
                for parameter in parameters {
                    append(parameterRow(name: parameter.name, detail: parameter.detail))
                }
            case .field(let title, let text):
                append(heading(display(title), spacing: 3))
                append(paragraph(inline(text), spacing: 6))
            case .spacer:
                let style = NSMutableParagraphStyle()
                style.minimumLineHeight = 2
                style.maximumLineHeight = 2
                append(NSAttributedString(string: " ", attributes: [
                    .font: NSFont.systemFont(ofSize: 2),
                    .paragraphStyle: style
                ]))
            }
        }
        return output
    }

    private static func display(_ title: String) -> String {
        title == "SeeAlso" ? "See Also" : title
    }

    private static func codeBlock(_ code: String, controller: TextViewController, spacing: CGFloat) -> NSAttributedString {
        let result = highlight(code, controller: controller)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 1
        style.paragraphSpacing = spacing
        style.lineBreakMode = .byCharWrapping
        result.addAttributes([
            .paragraphStyle: style,
            .quickHelpCodeBlock: NSColor.labelColor.withAlphaComponent(0.06)
        ], range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func highlight(_ code: String, controller: TextViewController) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let characters = Array(code)
        var index = 0

        func append(_ text: String, _ capture: CaptureName?) {
            guard !text.isEmpty else { return }
            result.append(NSAttributedString(string: text, attributes: controller.attributesFor(capture)))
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
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: bodySize - 0.5, weight: .regular)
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
        style.lineSpacing = 2
        style.paragraphSpacing = spacing
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func heading(_ title: String, spacing: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: bodySize, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ])
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = spacing
        style.paragraphSpacingBefore = 6
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func list(_ items: [String]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 4
        style.headIndent = 12
        style.tabStops = [NSTextTab(textAlignment: .left, location: 12)]
        for (index, item) in items.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            result.append(NSAttributedString(string: "\u{2022}\t"))
            result.append(inline(item))
        }
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func parameterRow(name: String, detail: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: bodySize - 1, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ])
        result.append(NSAttributedString(string: "\t"))
        result.append(inline(detail))
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 4
        style.headIndent = 96
        style.tabStops = [NSTextTab(textAlignment: .left, location: 96)]
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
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
        scrollView.autohidesScrollers = true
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
        let contentHeight = max(size.height, textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? size.height)
        textView.frame = NSRect(x: 0, y: 0, width: size.width, height: contentHeight + QuickHelpRenderer.inset * 2)

        scrollView.documentView = textView
        root.addSubview(scrollView)
        view = root
    }
}

final class QuickHelpTextView: NSTextView {
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layoutManager, let textContainer else { return }
        storage.enumerateAttribute(
            .quickHelpCodeBlock,
            in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            guard let color = value as? NSColor else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainer
            ) { fragment, _ in
                color.setFill()
                let box = fragment.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
                NSBezierPath(roundedRect: box.insetBy(dx: -8, dy: -3), xRadius: 5, yRadius: 5).fill()
            }
        }
    }
}

extension NSAttributedString.Key {
    static let quickHelpCodeBlock = NSAttributedString.Key("Quill.quickHelpCodeBlock")
}
