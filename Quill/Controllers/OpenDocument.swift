import Foundation
import Observation

@MainActor
@Observable
final class OpenDocument: Identifiable {
    struct PendingSelection: Equatable {
        let token: UUID
        let line: Int
        let column: Int
    }

    struct PendingRestore: Equatable {
        let token: UUID
        let selection: NSRange?
        let scroll: CGPoint?
    }

    let url: URL
    private(set) var isReadable: Bool
    var text: String
    private(set) var savedText: String
    var pendingSelection: PendingSelection?
    var pendingRestore: PendingRestore?

    nonisolated var id: URL { url }

    init(url: URL) {
        self.url = url
        let data = (try? Data(contentsOf: url)) ?? Data()
        if var decoded = String(data: data, encoding: .utf8) {
            if decoded.hasPrefix("\u{FEFF}") {
                decoded.removeFirst()
            }
            text = decoded
            savedText = decoded
            isReadable = true
        } else {
            text = ""
            savedText = ""
            isReadable = false
        }
    }

    var name: String { url.lastPathComponent }
    var isSwift: Bool { url.pathExtension.lowercased() == "swift" }
    var isDirty: Bool { isReadable && text != savedText }

    func save() throws {
        guard isReadable else { return }
        try Data(text.utf8).write(to: url, options: .atomic)
        savedText = text
    }

    func reloadFromDisk() {
        guard isReadable, !isDirty else { return }
        guard let data = try? Data(contentsOf: url),
              let decoded = String(data: data, encoding: .utf8)
        else { return }
        let clean = decoded.hasPrefix("\u{FEFF}") ? String(decoded.dropFirst()) : decoded
        guard clean != text else { return }
        text = clean
        savedText = clean
    }
}
