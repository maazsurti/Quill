import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import SwiftUI

final class DefinitionController: NSObject, @unchecked Sendable, JumpToDefinitionDelegate {
    private let service: LanguageServerService
    private let openDocument: (URL, Int, Int, Int, Int, String?) -> Void
    private let box = DocumentBox()
    private let editors = TextViewControllerBox()
    private let lock = NSLock()
    private var generation = 0
    private var latestLinks: Set<String> = []
    private var referenceTexts: [String: String] = [:]


    init(
        service: LanguageServerService,
        document: OpenDocument,
        openDocument: @escaping (URL, Int, Int, Int, Int, String?) -> Void
    ) {
        self.service = service
        self.openDocument = openDocument
        super.init()
        MainActor.assumeIsolated {
            box.document = document
        }
    }

    func attach(document: OpenDocument) {
        MainActor.assumeIsolated {
            box.document = document
        }
    }

    func queryLinks(forRange range: NSRange, textView: TextViewController) async -> [JumpToDefinitionLink]? {
        let token: Int = lock.withLock {
            generation += 1
            latestLinks.removeAll()
            referenceTexts.removeAll()
            return generation
        }
        let request: (URL, Position, String, String, Int?)? = await MainActor.run {
            editors.controller = textView
            guard let document = box.document, let textView = textView.textView else { return nil }
            let text = textView.string
            let starts = PositionMap.lineStarts(in: text)
            let position = PositionMap.position(of: range.location, starts: starts)
            let word = Self.word(in: text, at: range.location)
            let selection = textView.selectionManager.textSelections.first?.range.location
            return (document.url, position, word, text, selection)
        }
        guard let request else { return nil }
        let url = request.0
        var definitions = await service.definitions(url: url, position: request.1)
        guard token == lock.withLock({ generation }) else { return nil }
        var current = await stillCurrent(url: url, text: request.3, selection: request.4)
        guard current else { return nil }
        if definitions.isEmpty {
            let warm = await MainActor.run { service.isWarm }
            if !warm {
                try? await Task.sleep(for: .milliseconds(800))
                guard token == lock.withLock({ generation }) else { return nil }
                current = await stillCurrent(url: url, text: request.3, selection: request.4)
                guard current else { return nil }
                definitions = await service.definitions(url: url, position: request.1)
                guard token == lock.withLock({ generation }) else { return nil }
            }
        }
        guard !definitions.isEmpty else {
            await MainActor.run { NSSound.beep() }
            return nil
        }

        var links: [JumpToDefinitionLink] = []
        var seen: Set<String> = []
        for definition in definitions {
            guard let target = URL(string: definition.targetUri) else { continue }
            var line = definition.targetSelectionRange.start.line + 1
            let column = definition.targetSelectionRange.start.character + 1
            var endLine = definition.targetSelectionRange.end.line + 1
            var targetURL = target
            var content: String?
            if !target.isFileURL {
                guard let full = await service.referenceDocument(uri: definition.targetUri) else { continue }
                content = full
                if let excerpt = Self.excerpt(full, line: line, endLine: endLine, name: target.lastPathComponent) {
                    content = excerpt.text
                    line = excerpt.line
                    endLine = excerpt.endLine
                    targetURL = URL(string: target.absoluteString + "#excerpt-\(excerpt.startLine)") ?? target
                }
                lock.withLock { referenceTexts[targetURL.absoluteString] = content }
            }
            let text = content ?? (try? String(contentsOf: target, encoding: .utf8))
            let info = Self.declarationInfo(
                text: text ?? "",
                line: line,
                fallback: request.2.isEmpty ? targetURL.lastPathComponent : request.2
            )
            let identity = "\(info.title)|\(targetURL.absoluteString)|\(line)"
            guard seen.insert(identity).inserted else { continue }
            let detail = [info.type, targetURL.lastPathComponent, "\(line)"]
                .compactMap { $0 }
                .joined(separator: " · ")
            links.append(JumpToDefinitionLink(
                url: targetURL,
                targetRange: CursorPosition(line: line, column: column),
                targetEnd: CursorPosition(line: endLine, column: definition.targetSelectionRange.end.character + 1),
                label: info.title,
                detail: detail,
                section: target.isFileURL ? 1 : 0,
                isGeneratedInterface: !target.isFileURL,
                sourcePreview: "",
                documentation: nil,
                image: Image(systemName: target.isFileURL ? "chevron.left.forwardslash.chevron.right" : "swift"),
                imageColor: Color(nsColor: .secondaryLabelColor)
            ))
        }
        guard !links.isEmpty, token == lock.withLock({ generation }) else { return nil }
        links.sort { $0.section < $1.section }
        let identities = links.compactMap(\.url?.absoluteString)
        lock.withLock {
            latestLinks = Set(identities)
        }
        return links
    }

    func openLink(link: JumpToDefinitionLink) {
        guard let url = link.url else { return }
        let identity = url.absoluteString
        let allowed = lock.withLock { latestLinks.contains(identity) }
        guard allowed else { return }
        let content = lock.withLock { referenceTexts[identity] }
        let target = openDocument
        MainActor.assumeIsolated {
            target(
                url,
                link.targetRange.start.line,
                link.targetRange.start.column,
                link.targetEnd.start.line,
                link.targetEnd.start.column,
                content
            )
        }
    }

    private func stillCurrent(url: URL, text: String, selection: Int?) async -> Bool {
        await MainActor.run {
            guard let document = box.document, document.url == url, document.text == text else { return false }
            guard let textView = editors.controller?.textView else { return true }
            guard textView.window != nil, textView.string == text else { return false }
            return true
        }
    }

    private struct Excerpt {
        let text: String
        let line: Int
        let endLine: Int
        let startLine: Int
    }

    private static func excerpt(_ text: String, line: Int, endLine: Int, name: String) -> Excerpt? {
        let lines = text.components(separatedBy: "\n")
        guard lines.count > 400 else { return nil }
        let context = 160
        let start = max(0, min(line - 1, lines.count - 1) - context)
        let end = min(lines.count, max(endLine, line) + context)
        guard start > 0 || end < lines.count else { return nil }
        let header = "// \(name) excerpt, lines \(start + 1)-\(end) of \(lines.count)"
        let body = ([header, ""] + lines[start..<end]).joined(separator: "\n")
        return Excerpt(
            text: body,
            line: line - start + 2,
            endLine: max(endLine, line) - start + 2,
            startLine: start + 1
        )
    }

    private struct DeclarationInfo {
        let title: String
        let type: String?
    }

    private static func declarationInfo(text: String, line: Int, fallback: String) -> DeclarationInfo {
        guard !text.isEmpty else { return DeclarationInfo(title: fallback, type: nil) }
        let lines = text.components(separatedBy: "\n")
        guard !lines.isEmpty else { return DeclarationInfo(title: fallback, type: nil) }
        let index = min(max(line - 1, 0), lines.count - 1)
        var declaration = cleaned(lines[index])
        if declaration.count < 3 || [")", "}", "]"].contains(declaration.first.map(String.init) ?? "") {
            declaration = ""
            for offset in 1...6 {
                guard index + offset < lines.count else { break }
                let candidate = cleaned(lines[index + offset])
                guard candidate.count >= 3, isDeclaration(candidate) else { continue }
                declaration = candidate
                break
            }
        }
        if declaration.isEmpty { declaration = fallback }
        return DeclarationInfo(title: declaration, type: containingType(in: lines, before: index))
    }

    private static func cleaned(_ line: String) -> String {
        var value = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["public ", "open ", "internal ", "package ", "fileprivate ", "private "] {
            if value.hasPrefix(prefix) {
                value.removeFirst(prefix.count)
                break
            }
        }
        while value.hasSuffix("{") || value.hasSuffix("}") {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    private static func isDeclaration(_ line: String) -> Bool {
        let prefixes = [
            "func ", "init", "class ", "struct ", "enum ", "protocol ", "extension ",
            "var ", "let ", "typealias ", "case ", "operator ", "@interface ", "@protocol ",
            "@implementation ", "static ", "final ", "open class ", "public "
        ]
        return prefixes.contains { line.hasPrefix($0) }
    }

    private static func containingType(in lines: [String], before index: Int) -> String? {
        guard !lines.isEmpty else { return nil }
        for offset in 0...80 {
            let cursor = index - offset
            guard cursor >= 0 else { break }
            let line = lines[cursor].trimmingCharacters(in: .whitespaces)
            guard let range = line.range(of: "class ") ?? line.range(of: "struct ")
                ?? line.range(of: "enum ") ?? line.range(of: "protocol ")
                ?? line.range(of: "extension ") ?? line.range(of: "@interface ")
                ?? line.range(of: "@implementation ") else { continue }
            let rest = line[range.upperBound...]
            let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            if !name.isEmpty { return String(name) }
        }
        return nil
    }

    static func word(in text: String, at offset: Int) -> String {
        let units = Array(text.utf16)
        guard !units.isEmpty, offset >= 0, offset <= units.count else { return "" }
        var start = min(offset, units.count - 1)
        var end = min(offset, units.count)
        while start > 0, isIdentifier(units[start - 1]) { start -= 1 }
        while end < units.count, isIdentifier(units[end]) { end += 1 }
        guard start < end else { return "" }
        return String(utf16CodeUnits: Array(units[start..<end]), count: end - start)
    }

    private static func isIdentifier(_ value: UInt16) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }
}

@MainActor
final class DocumentBox {
    var document: OpenDocument?
}

final class TextViewControllerBox {
    weak var controller: TextViewController?
}
