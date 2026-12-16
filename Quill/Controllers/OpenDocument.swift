import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class OpenDocument: Identifiable {
    struct PendingSelection: Equatable {
        let token: UUID
        let line: Int
        let column: Int
        let length: Int
        let endLine: Int?
        let endColumn: Int?
        let flash: Bool

        init(
            token: UUID,
            line: Int,
            column: Int,
            length: Int = 0,
            endLine: Int? = nil,
            endColumn: Int? = nil,
            flash: Bool = false
        ) {
            self.token = token
            self.line = line
            self.column = column
            self.length = length
            self.endLine = endLine
            self.endColumn = endColumn
            self.flash = flash
        }
    }

    struct PendingRestore: Equatable {
        let token: UUID
        let selection: NSRange?
        let scroll: CGPoint?
    }

    let url: URL
    let isReadOnly: Bool
    private(set) var isReadable: Bool
    var text: String
    private(set) var savedText: String
    var pendingSelection: PendingSelection?
    var pendingRestore: PendingRestore?


    nonisolated var id: URL { url }

    init(url: URL, readOnly: Bool? = nil) {
        self.url = url
                self.isReadOnly = readOnly ?? Self.isReadOnlyLocation(url)
                if Self.isPreviewOnly(url) {
            text = ""
            savedText = ""
            isReadable = false
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            let exists = url.isFileURL && FileManager.default.fileExists(atPath: url.path)
            text = ""
            savedText = ""
            isReadable = !exists
            return
        }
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

    init(url: URL, readOnly: Bool, text: String) {
        self.url = url
                isReadOnly = readOnly
                self.text = text
        savedText = text
        isReadable = true
    }

    var isReferenceDocument: Bool { !url.isFileURL }

    private static func isPreviewOnly(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "xcassets"
            || url.pathExtension.lowercased() == "pdf"
            || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
            || UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }

    static func isReadOnlyLocation(_ url: URL) -> Bool {
        guard url.isFileURL else { return true }
        let path = url.standardizedFileURL.path
        guard url.pathExtension != "swiftinterface",
              !path.contains("/SourcePackages/checkouts/"),
              !path.contains("/Contents/Developer/Platforms/"),
              !path.contains("/Contents/Developer/Toolchains/") else {
            return true
        }
        return false
    }

    var name: String { url.lastPathComponent }
    var isSwift: Bool { url.pathExtension.lowercased() == "swift" }
    var isAssetCatalog: Bool { url.pathExtension.lowercased() == "xcassets" }
    var isPDF: Bool {
        url.isFileURL && url.pathExtension.lowercased() == "pdf"
    }
    var isImage: Bool {
        url.isFileURL
            && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
    var isVideo: Bool {
        url.isFileURL
            && UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }
    var isTextDocument: Bool { isReadable && !isImage && !isVideo && !isPDF && !isAssetCatalog }
    var isDirty: Bool { isReadable && !isReadOnly && text != savedText }

    func save() throws {
        guard isReadable else {
            throw NSError(
                domain: "Quill.OpenDocument",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Can't save an unreadable file."]
            )
        }
        guard !isReadOnly else {
            throw NSError(
                domain: "Quill.OpenDocument",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Can't save a read-only file."]
            )
        }
        try Data(text.utf8).write(to: url, options: .atomic)
        savedText = text
    }

    @discardableResult
    func reloadFromDisk() -> Bool {
        guard isReadable, !isDirty else { return false }
        guard let data = try? Data(contentsOf: url),
              let decoded = String(data: data, encoding: .utf8)
        else { return false }
        let clean = decoded.hasPrefix("\u{FEFF}") ? String(decoded.dropFirst()) : decoded
        guard clean != text else { return false }
        text = clean
        savedText = clean
        return true
    }
}
