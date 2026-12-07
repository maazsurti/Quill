import AppKit
import Observation

struct NavigatorRenameRequest: Equatable {
    let url: URL
    let token: UUID
}

@MainActor
@Observable
final class NavigatorActions {
    weak var controller: WorkspaceController?

    var selectedURL: URL?
    var selectedIsDirectory = false
    var selectedIsProject = false
    var isFocused = false
    var filterText = ""
    var renameRequest: NavigatorRenameRequest?
    var renameAppliedToken: UUID?
    var renameRow = -1
    @ObservationIgnored var applyRename: ((NavigatorRenameRequest) -> Void)?

    var hasSelection: Bool { selectedURL != nil }

    private var rootURL: URL? { controller?.rootURL }

    private var targetURL: URL? {
        selectedURL ?? rootURL
    }

    private var targetIsDirectory: Bool {
        selectedURL == nil || selectedIsDirectory
    }

    func clearSelection() {
        selectedURL = nil
        selectedIsDirectory = false
        selectedIsProject = false
    }

    func open() {
        guard let controller, let url = targetURL else { return }
        if selectedIsProject || url.standardizedFileURL == controller.projectURL.standardizedFileURL {
            controller.openProjectEditor()
        } else if !targetIsDirectory {
            controller.openDocument(at: url)
        }
    }

    func openInNewTab() {
        open()
    }

    func newFile() {
        create(isDirectory: false)
    }

    func newFolder() {
        create(isDirectory: true)
    }

    func rename() {
        guard let url = targetURL, !isProjectURL(url) else { return }
        requestRename(for: url)
    }

    private func requestRename(for url: URL) {
        let request = NavigatorRenameRequest(url: url, token: UUID())
        renameRequest = request
        applyRename?(request)
    }

    func duplicate() {
        guard let controller, let url = targetURL, !isProjectURL(url) else { return }
        let destination = uniqueCopy(of: url)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            controller.refreshFileTree()
        } catch {
            controller.status = error.localizedDescription
        }
    }

    func moveToTrash() {
        guard let controller, let url = targetURL else { return }
        guard !isProjectURL(url) else {
            confirm(
                title: "The project can’t be moved to Trash.",
                message: "Choose a file or folder inside the project instead.",
                confirmTitle: "OK",
                destructive: false
            )
            return
        }
        let document = controller.documents.first { $0.url.standardizedFileURL == url.standardizedFileURL }
        if document?.isDirty == true {
            let confirmed = confirm(
                title: "Move “\(url.lastPathComponent)” to Trash?",
                message: "Unsaved changes will be discarded.",
                confirmTitle: "Move to Trash",
                destructive: true
            )
            guard confirmed else { return }
        }
        if let document {
            controller.closeImmediately(document)
        }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            controller.refreshFileTree()
        } catch {
            controller.status = error.localizedDescription
        }
    }

    func revealInFinder() {
        guard let url = targetURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func showInFinder() {
        guard let url = targetURL else { return }
        let folder = targetIsDirectory ? url : url.deletingLastPathComponent()
        NSWorkspace.shared.open(folder)
    }

    func copyPath() {
        guard let url = targetURL else { return }
        copy(url.path)
    }

    func copyName() {
        guard let url = targetURL else { return }
        copy(url.lastPathComponent)
    }

    func rename(url: URL, to name: String) -> URL? {
        guard let controller else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !isProjectURL(url) else { return nil }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else { return nil }

        let document = controller.documents.first { $0.url.standardizedFileURL == url.standardizedFileURL }
        let shouldReopen = document != nil && controller.activeDocumentID?.standardizedFileURL == url.standardizedFileURL
        if let document {
            if document.isDirty {
                guard (try? document.save()) != nil else { return nil }
            }
            controller.closeImmediately(document)
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            controller.status = error.localizedDescription
            return nil
        }
        controller.refreshFileTree()
        if shouldReopen {
            controller.openDocument(at: destination)
        }
        return destination
    }

    private func create(isDirectory: Bool) {
        guard let controller, let directory = targetURL.map({ targetIsDirectory ? $0 : $0.deletingLastPathComponent() }) else { return }
        let preferred = isDirectory ? "Untitled Folder" : "Untitled"
        let url = uniqueURL(in: directory, preferred: preferred)
        do {
            if isDirectory {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            } else {
                guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            controller.refreshFileTree()
            requestRename(for: url)
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func uniqueURL(in directory: URL, preferred: String) -> URL {
        var candidate = directory.appendingPathComponent(preferred)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(preferred) \(index)")
            index += 1
        }
        return candidate
    }

    private func uniqueCopy(of url: URL) -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var candidate = directory.appendingPathComponent("\(stem) copy\(ext.isEmpty ? "" : ".\(ext)")")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem) copy \(index)\(ext.isEmpty ? "" : ".\(ext)")")
            index += 1
        }
        return candidate
    }

    private func isProjectURL(_ url: URL) -> Bool {
        guard let controller else { return false }
        let standardized = url.standardizedFileURL
        if standardized == controller.projectURL.standardizedFileURL { return true }
        if let container = controller.container, standardized == container.url.standardizedFileURL { return true }
        return false
    }

    private func copy(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    @discardableResult
    private func confirm(title: String, message: String, confirmTitle: String, destructive: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .warning : .informational
        alert.addButton(withTitle: confirmTitle)
        if destructive {
            alert.addButton(withTitle: "Cancel")
        }
        return alert.runModal() == .alertFirstButtonReturn
    }
}
