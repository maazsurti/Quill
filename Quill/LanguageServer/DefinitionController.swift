import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import SwiftUI

final class DefinitionController: NSObject, @unchecked Sendable, JumpToDefinitionDelegate {
    private let service: LanguageServerService
    private let openDocument: (URL, Int, Int) -> Void
    private let box = DocumentBox()

    init(
        service: LanguageServerService,
        document: OpenDocument,
        openDocument: @escaping (URL, Int, Int) -> Void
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
        let request: (URL, Position, String)? = await MainActor.run {
            guard let document = box.document, let textView = textView.textView else { return nil }
            let text = textView.string
            let starts = PositionMap.lineStarts(in: text)
            let position = PositionMap.position(of: range.location, starts: starts)
            let word = Self.word(in: text, at: range.location)
            return (document.url, position, word)
        }
        guard let request else { return nil }

        let definitions = await service.definitions(url: request.0, position: request.1)
        guard !definitions.isEmpty else { return nil }

        return definitions.compactMap { definition in
            guard let url = URL(string: definition.targetUri) else { return nil }
            let local = url.standardizedFileURL == request.0.standardizedFileURL
            return JumpToDefinitionLink(
                url: local ? nil : url,
                targetRange: CursorPosition(
                    line: definition.targetSelectionRange.start.line + 1,
                    column: definition.targetSelectionRange.start.character + 1
                ),
                typeName: request.2.isEmpty ? url.lastPathComponent : request.2,
                sourcePreview: "",
                documentation: nil,
                image: Image(systemName: "arrow.right.square.fill"),
                imageColor: Color(nsColor: .systemBlue)
            )
        }
    }

    func openLink(link: JumpToDefinitionLink) {
        guard let url = link.url else { return }
        let target = openDocument
        MainActor.assumeIsolated {
            target(url, link.targetRange.start.line, link.targetRange.start.column)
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
final class DocumentBox {
    var document: OpenDocument?
}
