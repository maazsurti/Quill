import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import SwiftUI

final class DefinitionController: NSObject, @unchecked Sendable, JumpToDefinitionDelegate {
    private let service: LanguageServerService
    private let openDocument: (URL, Int, Int, String?) -> Void
    private let box = DocumentBox()
    private let editors = TextViewControllerBox()
    private let lock = NSLock()
    private var generation = 0
    private var latestLinks: Set<String> = []
    private var referenceTexts: [String: String] = [:]


    init(
        service: LanguageServerService,
        document: OpenDocument,
        openDocument: @escaping (URL, Int, Int, String?) -> Void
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
        let waiting = await MainActor.run { service.state != .ready }
        if waiting {
            await MainActor.run { DefinitionWaitCursor.begin() }
        }
        let definitions = await service.definitions(url: url, position: request.1)
        if waiting {
            await MainActor.run { DefinitionWaitCursor.end() }
        }
        guard token == lock.withLock({ generation }) else { return nil }
        let current = await stillCurrent(url: url, text: request.3, selection: request.4)
        guard current else { return nil }
        guard !definitions.isEmpty else { return nil }

        var links: [JumpToDefinitionLink] = []
        for definition in definitions {
            guard let target = URL(string: definition.targetUri) else { continue }
            var content: String?
            if !target.isFileURL {
                content = await service.referenceDocument(uri: definition.targetUri)
                guard content != nil else { continue }
                lock.withLock { referenceTexts[target.absoluteString] = content }
            }
            links.append(JumpToDefinitionLink(
                url: target,
                targetRange: CursorPosition(
                    line: definition.targetSelectionRange.start.line + 1,
                    column: definition.targetSelectionRange.start.character + 1
                ),
                typeName: request.2.isEmpty ? target.lastPathComponent : request.2,
                sourcePreview: "",
                documentation: nil,
                image: Image(systemName: "arrow.right.square.fill"),
                imageColor: Color(nsColor: .systemBlue)
            ))
        }
        guard !links.isEmpty, token == lock.withLock({ generation }) else { return nil }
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
            target(url, link.targetRange.start.line, link.targetRange.start.column, content)
        }
    }

    private func stillCurrent(url: URL, text: String, selection: Int?) async -> Bool {
        await MainActor.run {
            guard let document = box.document, document.url == url, document.text == text else { return false }
            guard let textView = editors.controller?.textView else { return true }
            guard textView.window != nil, textView.string == text else { return false }
            guard let selection else { return true }
            return textView.selectionManager.textSelections.first?.range.location == selection
        }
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
private enum DefinitionWaitCursor {
    private static var depth = 0

    static func begin() {
        if depth == 0 { NSCursor.operationNotAllowed.push() }
        depth += 1
    }

    static func end() {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 0 { NSCursor.pop() }
    }
}

@MainActor
final class DocumentBox {
    var document: OpenDocument?
}

final class TextViewControllerBox {
    weak var controller: TextViewController?
}
