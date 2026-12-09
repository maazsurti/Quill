import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class OpenDocument: Identifiable {
    enum Kind: Equatable, Sendable {
        case file
        case project
    }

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
    let kind: Kind
    let isReadOnly: Bool
    private(set) var isReadable: Bool
    var text: String
    private(set) var savedText: String
    var pendingSelection: PendingSelection?
    var pendingRestore: PendingRestore?

    private let projectName: String?

    nonisolated var id: URL { url }

    init(url: URL, readOnly: Bool? = nil) {
        self.url = url
        kind = .file
        self.isReadOnly = readOnly ?? Self.isReadOnlyLocation(url)
        projectName = nil
        if Self.isPreviewOnly(url) {
            text = ""
            savedText = ""
            isReadable = false
            return
        }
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

    init(url: URL, readOnly: Bool, text: String) {
        self.url = url
        kind = .file
        isReadOnly = readOnly
        projectName = nil
        self.text = text
        savedText = text
        isReadable = true
    }

    var isReferenceDocument: Bool { !url.isFileURL }

    private static func isPreviewOnly(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "xcassets"
            || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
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

    init(projectURL: URL, name: String) {
        url = projectURL.standardizedFileURL
        kind = .project
        isReadOnly = true
        isReadable = false
        text = ""
        savedText = ""
        projectName = name
    }

    var name: String { projectName ?? url.lastPathComponent }
    var isSwift: Bool { url.pathExtension.lowercased() == "swift" }
    var isAssetCatalog: Bool { kind == .file && url.pathExtension.lowercased() == "xcassets" }
    var isImage: Bool {
        kind == .file
            && url.isFileURL
            && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
    var isTextDocument: Bool { isReadable && !isImage && !isAssetCatalog }
    var isDirty: Bool { isReadable && !isReadOnly && text != savedText }

    func save() throws {
        guard isReadable, !isReadOnly else { return }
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
