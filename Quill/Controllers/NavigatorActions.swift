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
    var isFocused = false
    var filterText = ""
    var renameRequest: NavigatorRenameRequest?
    var renameAppliedToken: UUID?
    var renameRow = -1
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var undoActionName = ""
    private(set) var redoActionName = ""
    @ObservationIgnored let undoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()
    @ObservationIgnored var applyRename: ((NavigatorRenameRequest) -> Void)?

    var hasSelection: Bool { selectedURL != nil }

    func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        refreshUndoState()
    }

    func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        refreshUndoState()
    }

    private func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
        undoActionName = undoManager.undoActionName
        redoActionName = undoManager.redoActionName
    }

    private var rootURL: URL? { controller?.rootURL }

    private var targetURL: URL? {
        selectedURL ?? rootURL
    }

    private var targetIsDirectory: Bool {
        guard let selectedURL else { return true }
        return selectedIsDirectory || isProjectURL(selectedURL)
    }

    func clearSelection() {
        selectedURL = nil
        selectedIsDirectory = false
    }

    func open() {
        guard let controller, let url = targetURL else { return }
        if !targetIsDirectory {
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
        guard let url = targetURL, !isProjectURL(url), isInsideRoot(url) else { return }
        requestRename(for: url)
    }

    private func requestRename(for url: URL) {
        let request = NavigatorRenameRequest(url: url, token: UUID())
        renameRequest = request
        applyRename?(request)
    }

    @discardableResult
    func duplicate() -> URL? {
        guard let controller, let url = targetURL, !isProjectURL(url), isInsideRoot(url) else { return nil }
        let destination = uniqueCopy(of: url)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            selectedURL = destination
            selectedIsDirectory = targetIsDirectory
            controller.refreshFileTree()
            controller.scheduleAutoBuild()
            registerUndo(actionName: "Duplicate") { actions in
                actions.trashItem(at: destination, actionName: "Duplicate")
            }
            return destination
        } catch {
            controller.status = error.localizedDescription
            return nil
        }
    }

    func moveToTrash() {
        guard let controller, let url = targetURL, !isProjectURL(url), isInsideRoot(url) else { return }
        let affected = affectedDocuments(of: url)
        if affected.contains(where: { $0.isDirty }) {
            let confirmed = confirm(
                title: "Move “\(url.lastPathComponent)” to Trash?",
                message: "Unsaved changes will be discarded.",
                confirmTitle: "Move to Trash",
                destructive: true
            )
            guard confirmed else { return }
        }
        for document in affected {
            controller.closeImmediately(document)
        }
        do {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            controller.refreshFileTree()
            controller.scheduleAutoBuild()
            if let trashedURL = resultingURL as URL? {
                registerUndo(actionName: "Move to Trash") { actions in
                    actions.restoreItem(from: trashedURL, to: url, actionName: "Move to Trash")
                }
            }
        } catch {
            controller.status = error.localizedDescription
        }
    }

    func openWithExternalEditor() {
        guard let url = targetURL, !targetIsDirectory else { return }
        if !NSWorkspace.shared.open(url) {
            controller?.status = "Couldn't open \(url.lastPathComponent)"
        }
    }

    func revealInFinder() {
        guard let url = targetURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func showInFinder() {
        guard let url = targetURL else { return }
        let folder = targetIsDirectory ? url : url.deletingLastPathComponent()
        if !NSWorkspace.shared.open(folder) {
            controller?.status = "Couldn't open \(folder.lastPathComponent) in Finder"
        }
    }

    func copyPath() {
        guard let url = targetURL else { return }
        controller?.copyToPasteboard(url.path, successMessage: "Copied path")
    }

    func copyName() {
        guard let url = targetURL else { return }
        controller?.copyToPasteboard(url.lastPathComponent, successMessage: "Copied name")
    }

    func rename(url: URL, to name: String) -> URL? {
        guard let controller else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(trimmed) else {
            controller.status = "Invalid name"
            return nil
        }
        guard !isProjectURL(url) else {
            controller.status = "Can't rename the project"
            return nil
        }
        guard isInsideRoot(url) else {
            controller.status = "Can't rename this item"
            return nil
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            controller.status = "“\(trimmed)” already exists"
            return nil
        }

        let affected = affectedDocuments(of: url)
        let activeURL = controller.activeDocumentID
        for document in affected where document.isDirty {
            do {
                try document.save()
            } catch {
                controller.status = statusLine(from: error.localizedDescription)
                return nil
            }
        }
        for document in affected {
            controller.closeImmediately(document)
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            controller.status = error.localizedDescription
            return nil
        }
        controller.refreshFileTree()
        controller.scheduleAutoBuild()
        for document in affected {
            controller.openDocument(at: mappedURL(of: document.url, from: url, to: destination))
        }
        if let activeURL, affected.contains(where: { standardized($0.url) == standardized(activeURL) }) {
            controller.openDocument(at: mappedURL(of: activeURL, from: url, to: destination))
        }
        registerUndo(actionName: "Rename") { actions in
            actions.moveItem(from: destination, to: url, actionName: "Rename")
        }
        return destination
    }

    private func registerUndo(actionName: String, _ handler: @escaping (NavigatorActions) -> Void) {
        undoManager.beginUndoGrouping()
        undoManager.setActionName(actionName)
        undoManager.registerUndo(withTarget: self, handler: handler)
        undoManager.endUndoGrouping()
        refreshUndoState()
    }

    private func trashItem(at url: URL, actionName: String) {
        guard let controller else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            controller.status = "“\(url.lastPathComponent)” no longer exists"
            return
        }
        let affected = affectedDocuments(of: url)
        for document in affected {
            controller.closeImmediately(document)
        }
        do {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            if let selectedURL, standardized(selectedURL) == standardized(url) {
                clearSelection()
            }
            controller.refreshFileTree()
            controller.scheduleAutoBuild()
            if let trashedURL = resultingURL as URL? {
                registerUndo(actionName: actionName) { actions in
                    actions.restoreItem(from: trashedURL, to: url, actionName: actionName)
                }
            }
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func restoreItem(from trashedURL: URL, to originalURL: URL, actionName: String) {
        guard let controller else { return }
        guard FileManager.default.fileExists(atPath: trashedURL.path) else {
            controller.status = "Couldn't find “\(originalURL.lastPathComponent)” in Trash"
            return
        }
        guard !FileManager.default.fileExists(atPath: originalURL.path) else {
            controller.status = "“\(originalURL.lastPathComponent)” already exists"
            return
        }
        do {
            try FileManager.default.moveItem(at: trashedURL, to: originalURL)
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: originalURL.path, isDirectory: &isDirectory)
            selectedURL = originalURL
            selectedIsDirectory = isDirectory.boolValue
            controller.refreshFileTree()
            controller.scheduleAutoBuild()
            registerUndo(actionName: actionName) { actions in
                actions.trashItem(at: originalURL, actionName: actionName)
            }
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func moveItem(from source: URL, to destination: URL, actionName: String) {
        guard let controller else { return }
        guard FileManager.default.fileExists(atPath: source.path) else {
            controller.status = "“\(source.lastPathComponent)” no longer exists"
            return
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            controller.status = "“\(destination.lastPathComponent)” already exists"
            return
        }
        let affected = affectedDocuments(of: source)
        let activeURL = controller.activeDocumentID
        for document in affected {
            controller.closeImmediately(document)
        }
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            controller.status = error.localizedDescription
            return
        }
        selectedURL = destination
        controller.refreshFileTree()
        controller.scheduleAutoBuild()
        for document in affected {
            controller.openDocument(at: mappedURL(of: document.url, from: source, to: destination))
        }
        if let activeURL, affected.contains(where: { standardized($0.url) == standardized(activeURL) }) {
            controller.openDocument(at: mappedURL(of: activeURL, from: source, to: destination))
        }
        registerUndo(actionName: actionName) { actions in
            actions.moveItem(from: destination, to: source, actionName: actionName)
        }
    }

    private func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return !name.unicodeScalars.contains { $0 == "/" || $0 == ":" || $0.value < 0x20 || $0.value == 0x7F }
    }

    private func affectedDocuments(of url: URL) -> [OpenDocument] {
        guard let controller else { return [] }
        let target = standardized(url)
        let prefix = target.path + "/"
        return controller.documents.filter {
            let path = standardized($0.url).path
            return path == target.path || path.hasPrefix(prefix)
        }
    }

    private func mappedURL(of documentURL: URL, from oldURL: URL, to newURL: URL) -> URL {
        let base = standardized(oldURL).path
        let path = standardized(documentURL).path
        guard path != base, path.hasPrefix(base + "/") else { return newURL }
        return newURL.appendingPathComponent(String(path.dropFirst(base.count + 1)))
    }

    private func create(isDirectory: Bool) {
        guard let controller, let directory = targetURL.map({ targetIsDirectory ? $0 : $0.deletingLastPathComponent() }), isInsideRoot(directory) else { return }
        let url: URL
        if isDirectory {
            url = uniqueURL(in: directory, preferred: "New Folder")
        } else {
            let base = uniqueBaseName(in: directory, baseName: "Untitled", fileExtension: dominantExtension(in: directory))
            url = directory.appendingPathComponent(base)
        }
        do {
            if isDirectory {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            } else {
                guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            controller.refreshFileTree()
            controller.scheduleAutoBuild()
            if !isDirectory {
                controller.openDocument(at: url)
            }
            let actionName = isDirectory ? "New Folder" : "New File"
            registerUndo(actionName: actionName) { actions in
                actions.trashItem(at: url, actionName: actionName)
            }
            requestRename(for: url)
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func dominantExtension(in directory: URL) -> String {
        if let found = bestExtension(in: directory) {
            return found
        }
        if let rootURL, rootURL.standardizedFileURL != directory.standardizedFileURL,
           let found = bestExtension(in: rootURL) {
            return found
        }
        return "swift"
    }

    private func bestExtension(in directory: URL) -> String? {
        extensionCounts(in: directory).sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            if (lhs.key == "swift") != (rhs.key == "swift") { return lhs.key == "swift" }
            return lhs.key < rhs.key
        }.first?.key
    }

    private func extensionCounts(in directory: URL) -> [String: Int] {
        var counts: [String: Int] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return counts }
        var visited = 0
        for case let entry as URL in enumerator {
            visited += 1
            if visited > 10_000 {
                break
            }
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard !isDirectory else { continue }
            let ext = entry.pathExtension.lowercased()
            guard !ext.isEmpty else { continue }
            counts[ext, default: 0] += 1
        }
        return counts
    }

    private func uniqueBaseName(in directory: URL, baseName: String, fileExtension: String) -> String {
        var candidate = "\(baseName).\(fileExtension)"
        var index = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = "\(baseName) \(index).\(fileExtension)"
            index += 1
        }
        return candidate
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

    private func standardized(_ url: URL) -> URL {
        URL(fileURLWithPath: canonicalPath(url))
    }

    private func canonicalPath(_ url: URL) -> String {
        FileTree.canonicalPath(url)
    }

    private func isProjectURL(_ url: URL) -> Bool {
        guard let controller else { return false }
        let target = standardized(url)
        if target == standardized(controller.rootURL) { return true }
        if target == standardized(controller.projectURL) { return true }
        if let container = controller.container, target == standardized(container.url) { return true }
        return false
    }

    private func isInsideRoot(_ url: URL) -> Bool {
        guard let rootURL else { return false }
        let root = standardized(rootURL).path
        let path = standardized(url).path
        return path == root || path.hasPrefix(root + "/")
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
