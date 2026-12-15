import Foundation
import Observation

enum AssetCatalogEditorError: LocalizedError, Equatable {
    case emptyName
    case invalidName(String)
    case duplicateName(String)
    case notFound(String)
    case outsideCatalog(String)
    case readOnly(String)
    case slotNotFound(String)
    case collision(String)
    case invalidOperation(String)

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Name is empty."
        case let .invalidName(name):
            return "\u{201C}\(name)\u{201D} is not a valid name."
        case let .duplicateName(name):
            return "An item named \u{201C}\(name)\u{201D} already exists in this folder."
        case let .notFound(path):
            return "No item at \(path)."
        case let .outsideCatalog(path):
            return "\(path) is outside the catalog."
        case let .readOnly(path):
            return "\(path) is read-only."
        case let .slotNotFound(slot):
            return "No slot \(slot) in this set."
        case let .collision(path):
            return "An item already exists at \(path)."
        case let .invalidOperation(message):
            return message
        }
    }
}

@MainActor
@Observable
final class AssetCatalogEditor {
    enum AppearanceMode {
        case none
        case dark
    }

    enum ScalesMode {
        case individual
        case single
    }

    enum RenderIntent: String {
        case `default`
        case original
        case template
    }

    enum AttributeChange: Equatable {
        case applied
        case needsConfirmation(removedFiles: [URL])
    }

    private typealias Job = @Sendable () async throws -> Void

    struct FileMove: Sendable {
        let from: URL
        let to: URL
    }

    struct ContentsEdit: Sendable {
        let directory: URL
        let before: [String: AssetJSONValue]
        var after: [String: AssetJSONValue]
        var removed: [FileMove] = []
        var added: [FileMove] = []
    }

    let url: URL
    private(set) var catalog: AssetCatalog
    @ObservationIgnored let undoManager: UndoManager
    var selectedPath: String?

    @ObservationIgnored private var watcher: FinderFolderWatcher?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var jobChain: Task<Void, Never>?
    @ObservationIgnored private var lastJobTask: Task<Void, Never>?
    @ObservationIgnored private var lastJobError: String?

    init(url: URL, undoManager: UndoManager? = nil) throws {
        self.url = url.standardizedFileURL
        self.catalog = try AssetCatalog.load(url: self.url)
        self.undoManager = undoManager ?? UndoManager()
        self.undoManager.groupsByEvent = false
        startWatcher()
    }

    private init(url: URL, catalog: AssetCatalog, undoManager: UndoManager? = nil) {
        self.url = url.standardizedFileURL
        self.catalog = catalog
        self.undoManager = undoManager ?? UndoManager()
        self.undoManager.groupsByEvent = false
        startWatcher()
    }

    static func open(url: URL, undoManager: UndoManager? = nil) async throws -> AssetCatalogEditor {
        let loaded = try await Task.detached(priority: .userInitiated) {
            try AssetCatalog.load(url: url)
        }.value
        return AssetCatalogEditor(url: url, catalog: loaded, undoManager: undoManager)
    }

    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }

    func reload() async throws {
        let catalogURL = url
        let loaded = try await Task.detached(priority: .userInitiated) {
            try AssetCatalog.load(url: catalogURL)
        }.value
        catalog = loaded
        if let selectedPath, !allItemPaths().contains(selectedPath) {
            self.selectedPath = nil
        }
    }

    func treeJSON() -> [String: Any] {
        catalog.jsonObject()
    }

    func undoLast() async throws -> String? {
        guard undoManager.canUndo else { return nil }
        let name = undoManager.undoActionName
        lastJobError = nil
        lastJobTask = nil
        undoManager.undo()
        if let lastJobTask {
            await lastJobTask.value
        }
        if let lastJobError {
            throw AssetCatalogEditorError.invalidOperation(lastJobError)
        }
        return name
    }

    func redoLast() async throws -> String? {
        guard undoManager.canRedo else { return nil }
        let name = undoManager.redoActionName
        lastJobError = nil
        lastJobTask = nil
        undoManager.redo()
        if let lastJobTask {
            await lastJobTask.value
        }
        if let lastJobError {
            throw AssetCatalogEditorError.invalidOperation(lastJobError)
        }
        return name
    }

    @discardableResult
    func createImageSet(in folder: URL, name: String? = nil) async throws -> URL {
        try await create(kindExtension: "imageset", baseName: "Image", in: folder, name: name, actionName: "Add Image Set")
    }

    @discardableResult
    func createColorSet(in folder: URL, name: String? = nil) async throws -> URL {
        try await create(kindExtension: "colorset", baseName: "Color", in: folder, name: name, actionName: "Add Color Set")
    }

    @discardableResult
    func createFolder(in folder: URL, name: String? = nil) async throws -> URL {
        try await create(kindExtension: "", baseName: "Folder", in: folder, name: name, actionName: "Add Folder")
    }

    private func create(kindExtension: String, baseName: String, in folder: URL, name: String?, actionName: String) async throws -> URL {
        let parent = try standardizedInsideCatalog(folder)
        if AssetCatalog.isAssetSetDirectory(parent) {
            throw AssetCatalogEditorError.invalidOperation("\(parent.path) is not a folder.")
        }
        let validatedName = try name.map { try Self.validatedDisplayName($0, suffix: kindExtension) }
        let created: URL = try await Self.offMain {
            let manager = FileManager.default
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw AssetCatalogEditorError.notFound(parent.path)
            }
            let display: String
            if let validatedName {
                if try Self.siblingDisplayNames(in: parent).contains(validatedName.lowercased()) {
                    throw AssetCatalogEditorError.duplicateName(validatedName)
                }
                display = validatedName
            } else {
                let taken = try Self.siblingDisplayNames(in: parent)
                display = Self.uniqueDisplayName(base: baseName, taken: taken)
            }
            let directoryName = kindExtension.isEmpty ? display : "\(display).\(kindExtension)"
            let directory = parent.appendingPathComponent(directoryName)
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                try AssetJSONValue.writeObject(AssetJSONValue.defaultContents(kind: kindExtension), to: directory)
            } catch {
                try? manager.removeItem(at: directory)
                throw error
            }
            return directory.standardizedFileURL
        }
        try await reload()
        selectedPath = created.path
        let box = RefBox<URL?>(nil)
        let directory = created
        registerPair(
            name: actionName,
            job: { [self] in
                try await Self.offMain {
                    let holding = box.value ?? Self.holdingURL(for: directory.lastPathComponent)
                    box.value = holding
                    try Self.moveItem(at: directory, to: holding)
                }
            },
            opposite: { [self] in
                try await Self.offMain {
                    guard let holding = box.value else {
                        throw AssetCatalogEditorError.invalidOperation("The created item is no longer available to restore.")
                    }
                    try Self.moveItem(at: holding, to: directory)
                }
            }
        )
        return created
    }

    @discardableResult
    func rename(_ item: URL, to name: String) async throws -> URL {
        let source = try standardizedExistingItem(item)
        try ensureEditableItem(source)
        let suffix = AssetCatalog.isAssetSetDirectory(source) ? source.pathExtension.lowercased() : ""
        let display = try Self.validatedDisplayName(name, suffix: suffix)
        let oldDisplay = AssetCatalog.displayName(forDirectoryAt: source)
        let destination: URL = try await Self.offMain {
            let parent = source.deletingLastPathComponent()
            let taken = try Self.siblingDisplayNames(in: parent)
            if display.lowercased() != oldDisplay.lowercased(), taken.contains(display.lowercased()) {
                throw AssetCatalogEditorError.duplicateName(display)
            }
            let directoryName = suffix.isEmpty ? display : "\(display).\(suffix)"
            let target = parent.appendingPathComponent(directoryName).standardizedFileURL
            guard target != source else { return source }
            try FileManager.default.moveItem(at: source, to: target)
            return target
        }
        try await reload()
        updateSelection(from: source, to: destination)
        registerPair(
            name: "Rename \u{201C}\(oldDisplay)\u{201D}",
            job: { [self] in try await Self.offMain { try Self.moveItem(at: destination, to: source) } },
            opposite: { [self] in try await Self.offMain { try Self.moveItem(at: source, to: destination) } }
        )
        return destination
    }

    func delete(_ item: URL) async throws {
        let source = try standardizedExistingItem(item)
        try ensureEditableItem(source)
        let display = AssetCatalog.displayName(forDirectoryAt: source)
        let box = RefBox<URL?>(nil)
        try await Self.offMain {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: source, resultingItemURL: &resulting)
            box.value = (resulting as URL?) ?? source
        }
        try await reload()
        if let selectedPath, selectedPath == source.path || selectedPath.hasPrefix(source.path + "/") {
            self.selectedPath = nil
        }
        registerPair(
            name: "Delete \u{201C}\(display)\u{201D}",
            job: { [self] in
                try await Self.offMain {
                    guard let trashURL = box.value else {
                        throw AssetCatalogEditorError.invalidOperation("The deleted item is no longer in the Trash.")
                    }
                    try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Self.moveItem(at: trashURL, to: source)
                }
            },
            opposite: { [self] in
                try await Self.offMain {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: source, resultingItemURL: &resulting)
                    box.value = (resulting as URL?) ?? source
                }
            }
        )
    }

    @discardableResult
    func move(_ item: URL, into folder: URL) async throws -> URL {
        let source = try standardizedExistingItem(item)
        try ensureEditableItem(source)
        let parent = try standardizedInsideCatalog(folder)
        if AssetCatalog.isAssetSetDirectory(parent) {
            throw AssetCatalogEditorError.invalidOperation("\(parent.path) is not a folder.")
        }
        if parent.path == source.path || parent.path.hasPrefix(source.path + "/") {
            throw AssetCatalogEditorError.invalidOperation("An item cannot be moved into itself.")
        }
        let display = AssetCatalog.displayName(forDirectoryAt: source)
        let destination: URL = try await Self.offMain {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw AssetCatalogEditorError.notFound(parent.path)
            }
            if parent == source.deletingLastPathComponent() { return source }
            let taken = try Self.siblingDisplayNames(in: parent)
            if taken.contains(display.lowercased()) {
                throw AssetCatalogEditorError.duplicateName(display)
            }
            let target = parent.appendingPathComponent(source.lastPathComponent).standardizedFileURL
            try FileManager.default.moveItem(at: source, to: target)
            return target
        }
        if destination != source {
            try await reload()
            updateSelection(from: source, to: destination)
            registerPair(
                name: "Move \u{201C}\(display)\u{201D}",
                job: { [self] in try await Self.offMain { try Self.moveItem(at: destination, to: source) } },
                opposite: { [self] in try await Self.offMain { try Self.moveItem(at: source, to: destination) } }
            )
        }
        return destination
    }

    @discardableResult
    func setImageFile(_ file: URL, for slot: AssetImageSlot, in imageSet: URL) async throws -> URL {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let source = file.standardizedFileURL
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        let result: (ContentsEdit, URL) = try await Self.offMain {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                throw AssetCatalogEditorError.notFound(source.path)
            }
            var object = try Self.readObject(at: setURL)
            guard let index = Self.imageSlotIndex(in: object, slot: slot) else {
                throw AssetCatalogEditorError.slotNotFound(Self.describe(slot))
            }
            let before = object
            var entries = Self.entryObjects(object, key: "images")
            let oldFilename = entries[index]["filename"]?.stringValue
            let manager = FileManager.default
            let directoryNames = Set((try? manager.contentsOfDirectory(atPath: setURL.path)) ?? [])
            var candidate = source.lastPathComponent
            if candidate != oldFilename {
                let referenced = Set(entries.compactMap { $0["filename"]?.stringValue })
                var attempt = 1
                while directoryNames.contains(candidate) || referenced.contains(candidate) {
                    candidate = Self.numberedFileName(source.lastPathComponent, attempt: attempt)
                    attempt += 1
                }
            }
            let destination = setURL.appendingPathComponent(candidate)
            var edit = ContentsEdit(directory: setURL, before: before, after: before)
            if let oldFilename, !oldFilename.isEmpty {
                let oldURL = setURL.appendingPathComponent(oldFilename)
                let stillReferenced = entries.indices.contains { $0 != index && entries[$0]["filename"]?.stringValue == oldFilename }
                if manager.fileExists(atPath: oldURL.path), !stillReferenced {
                    let holding = Self.holdingURL(for: candidate)
                    try Self.moveToHolding(at: oldURL, to: holding, manager: manager)
                    edit.removed.append(FileMove(from: oldURL, to: holding))
                }
            }
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.copyItem(at: source, to: destination)
            edit.added.append(FileMove(from: destination, to: Self.holdingURL(for: candidate)))
            entries[index]["filename"] = .string(candidate)
            object["images"] = .array(entries.map(AssetJSONValue.object))
            edit.after = object
            try AssetJSONValue.writeObject(object, to: setURL)
            return (edit, destination.standardizedFileURL)
        }
        try await commitContentsEdit(result.0, name: "Set Image in \u{201C}\(display)\u{201D}")
        return result.1
    }

    func clearImageSlot(_ slot: AssetImageSlot, in imageSet: URL) async throws {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        let edit: ContentsEdit = try await Self.offMain {
            var object = try Self.readObject(at: setURL)
            guard let index = Self.imageSlotIndex(in: object, slot: slot) else {
                throw AssetCatalogEditorError.slotNotFound(Self.describe(slot))
            }
            let before = object
            var entries = Self.entryObjects(object, key: "images")
            let oldFilename = entries[index]["filename"]?.stringValue
            entries[index].removeValue(forKey: "filename")
            object["images"] = .array(entries.map(AssetJSONValue.object))
            var edit = ContentsEdit(directory: setURL, before: before, after: object)
            let manager = FileManager.default
            if let oldFilename, !oldFilename.isEmpty {
                let stillReferenced = entries.contains { $0["filename"]?.stringValue == oldFilename }
                let oldURL = setURL.appendingPathComponent(oldFilename)
                if manager.fileExists(atPath: oldURL.path), !stillReferenced {
                    let holding = Self.holdingURL(for: oldFilename)
                    try Self.moveToHolding(at: oldURL, to: holding, manager: manager)
                    edit.removed.append(FileMove(from: oldURL, to: holding))
                }
            }
            try AssetJSONValue.writeObject(object, to: setURL)
            return edit
        }
        try await commitContentsEdit(edit, name: "Clear Image in \u{201C}\(display)\u{201D}")
    }

    func setImageScales(_ mode: ScalesMode, in imageSet: URL, confirmFileRemoval: Bool = false) async throws -> AttributeChange {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        return try await applyTransform(
            in: setURL,
            name: "Change Scales in \u{201C}\(display)\u{201D}",
            confirmFileRemoval: confirmFileRemoval
        ) { object in
            Self.transformImageScales(object, single: mode == .single)
        }
    }

    func setImageAppearances(_ mode: AppearanceMode, in imageSet: URL, confirmFileRemoval: Bool = false) async throws -> AttributeChange {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        return try await applyTransform(
            in: setURL,
            name: "Change Appearances in \u{201C}\(display)\u{201D}",
            confirmFileRemoval: confirmFileRemoval
        ) { object in
            Self.transformImageAppearances(object, dark: mode == .dark)
        }
    }

    func setRenderAs(_ intent: RenderIntent, in imageSet: URL) async throws {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        let value: AssetJSONValue? = intent == .default ? nil : .string(intent.rawValue)
        try await applyProperty(in: setURL, key: "template-rendering-intent", value: value, name: "Change Render As in \u{201C}\(display)\u{201D}")
    }

    func setPreservesVector(_ preserves: Bool, in imageSet: URL) async throws {
        let setURL = try editableSetURL(imageSet, extension: "imageset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        let value: AssetJSONValue? = preserves ? .bool(true) : nil
        try await applyProperty(in: setURL, key: "preserves-vector-representation", value: value, name: "Change Vector Data in \u{201C}\(display)\u{201D}")
    }

    func setColor(_ value: AssetColorValue, for slot: AssetColorSlot, in colorSet: URL) async throws {
        let setURL = try editableSetURL(colorSet, extension: "colorset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        guard let space = Self.normalizedColorSpace(value.colorSpace) else {
            throw AssetCatalogEditorError.invalidOperation("Color space \u{201C}\(value.colorSpace)\u{201D} is not supported. Use srgb or display-p3.")
        }
        let components: [String: AssetJSONValue] = [
            "red": .string(Self.componentString(value.red)),
            "green": .string(Self.componentString(value.green)),
            "blue": .string(Self.componentString(value.blue)),
            "alpha": .string(Self.componentString(value.alpha)),
        ]
        let colorObject: [String: AssetJSONValue] = [
            "color-space": .string(space),
            "components": .object(components),
        ]
        let edit: ContentsEdit = try await Self.offMain {
            var object = try Self.readObject(at: setURL)
            let before = object
            var entries = Self.entryObjects(object, key: "colors")
            if let index = entries.firstIndex(where: { Self.matchesColorSlot($0, slot) }) {
                entries[index]["color"] = .object(colorObject)
            } else {
                var entry: [String: AssetJSONValue] = ["idiom": .string(slot.idiom)]
                if slot.dark {
                    entry["appearances"] = .array([.object([
                        "appearance": .string("luminosity"),
                        "value": .string("dark"),
                    ])])
                }
                entry["color"] = .object(colorObject)
                entries.append(entry)
            }
            object["colors"] = .array(entries.map(AssetJSONValue.object))
            try AssetJSONValue.writeObject(object, to: setURL)
            return ContentsEdit(directory: setURL, before: before, after: object)
        }
        try await commitContentsEdit(edit, name: "Set Color in \u{201C}\(display)\u{201D}")
    }

    func setColorAppearances(_ mode: AppearanceMode, in colorSet: URL) async throws {
        let setURL = try editableSetURL(colorSet, extension: "colorset")
        let display = AssetCatalog.displayName(forDirectoryAt: setURL)
        try await applyTransform(
            in: setURL,
            name: "Change Appearances in \u{201C}\(display)\u{201D}",
            confirmFileRemoval: true
        ) { object in
            Self.transformColorAppearances(object, dark: mode == .dark)
        }
    }

    func setProvidesNamespace(_ provides: Bool, in folder: URL) async throws {
        let folderURL = try standardizedInsideCatalog(folder)
        guard folderURL != url else {
            throw AssetCatalogEditorError.invalidOperation("The catalog root always provides a namespace.")
        }
        if AssetCatalog.isAssetSetDirectory(folderURL) {
            throw AssetCatalogEditorError.invalidOperation("\(folderURL.path) is not a folder.")
        }
        let display = folderURL.lastPathComponent
        let value: AssetJSONValue? = provides ? .bool(true) : nil
        try await applyProperty(in: folderURL, key: "provides-namespace", value: value, name: "Change Namespace in \u{201C}\(display)\u{201D}")
    }

    private func standardizedInsideCatalog(_ item: URL) throws -> URL {
        let standardized = item.standardizedFileURL
        let rootPath = url.path
        guard standardized.path == rootPath || standardized.path.hasPrefix(rootPath + "/") else {
            throw AssetCatalogEditorError.outsideCatalog(standardized.path)
        }
        return standardized
    }

    private func standardizedExistingItem(_ item: URL) throws -> URL {
        let standardized = try standardizedInsideCatalog(item)
        guard standardized != url else {
            throw AssetCatalogEditorError.invalidOperation("The catalog root cannot be renamed, deleted or moved.")
        }
        return standardized
    }

    private func editableSetURL(_ item: URL, extension expected: String) throws -> URL {
        let standardized = try standardizedInsideCatalog(item)
        guard standardized.pathExtension.lowercased() == expected else {
            if AssetCatalog.isAssetSetDirectory(standardized) {
                throw AssetCatalogEditorError.readOnly(standardized.path)
            }
            throw AssetCatalogEditorError.invalidOperation("\(standardized.path) is not a .\(expected) set.")
        }
        return standardized
    }

    private func ensureEditableItem(_ item: URL) throws {
        if AssetCatalog.isAssetSetDirectory(item) {
            let ext = item.pathExtension.lowercased()
            guard ext == "imageset" || ext == "colorset" else {
                throw AssetCatalogEditorError.readOnly(item.path)
            }
        }
    }

    private func updateSelection(from source: URL, to destination: URL) {
        guard let selectedPath else { return }
        if selectedPath == source.path {
            self.selectedPath = destination.path
        } else if selectedPath.hasPrefix(source.path + "/") {
            self.selectedPath = destination.path + selectedPath.dropFirst(source.path.count)
        }
    }

    private func allItemPaths() -> Set<String> {
        var paths: Set<String> = [catalog.root.url.standardizedFileURL.path]
        func walk(_ folder: AssetCatalog.Folder) {
            for child in folder.folders {
                paths.insert(child.url.standardizedFileURL.path)
                walk(child)
            }
            for asset in folder.assets {
                paths.insert(asset.url.standardizedFileURL.path)
            }
        }
        walk(catalog.root)
        return paths
    }

    private func startWatcher() {
        watcher = FinderFolderWatcher(root: url) { [weak self] _ in
            self?.scheduleReload()
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                try await self?.reload()
            } catch {
            }
        }
    }

    private func registerPair(name: String, job: @escaping Job, opposite: @escaping Job) {
        undoManager.beginUndoGrouping()
        undoManager.setActionName(name)
        undoManager.registerUndo(withTarget: self) { editor in
            editor.registerPair(name: name, job: opposite, opposite: job)
            editor.enqueue(job: job)
        }
        undoManager.endUndoGrouping()
    }

    private func enqueue(job: @escaping Job) {
        let previous = jobChain
        let task = Task { @MainActor in
            _ = await previous?.value
            do {
                try await job()
                try await reload()
            } catch {
                lastJobError = error.localizedDescription
            }
        }
        jobChain = task
        lastJobTask = task
    }

    private func commitContentsEdit(_ edit: ContentsEdit, name: String) async throws {
        try await reload()
        registerPair(
            name: name,
            job: { [self] in try await Self.applyContentsEdit(edit, useAfter: false) },
            opposite: { [self] in try await Self.applyContentsEdit(edit, useAfter: true) }
        )
    }

    private func applyProperty(in directory: URL, key: String, value: AssetJSONValue?, name: String) async throws {
        let edit: ContentsEdit? = try await Self.offMain {
            var object = try Self.readObject(at: directory)
            let before = object
            object = Self.settingProperty(object, key: key, value: value)
            guard object != before else { return nil }
            try AssetJSONValue.writeObject(object, to: directory)
            return ContentsEdit(directory: directory, before: before, after: object)
        }
        if let edit {
            try await commitContentsEdit(edit, name: name)
        }
    }

    private func applyTransform(
        in directory: URL,
        name: String,
        confirmFileRemoval: Bool,
        transform: @escaping @Sendable ([String: AssetJSONValue]) -> ([String: AssetJSONValue], [String])
    ) async throws -> AttributeChange {
        let outcome: (ContentsEdit?, [String]) = try await Self.offMain {
            let object = try Self.readObject(at: directory)
            let (after, removedNames) = transform(object)
            if !removedNames.isEmpty, !confirmFileRemoval {
                let referenced = Self.referencedFileNames(in: after)
                let wouldRemove = removedNames.filter { !referenced.contains($0) }
                if !wouldRemove.isEmpty {
                    return (nil, wouldRemove)
                }
            }
            if after == object {
                return (nil, [])
            }
            var edit = ContentsEdit(directory: directory, before: object, after: after)
            let manager = FileManager.default
            let stillReferenced = Self.referencedFileNames(in: after)
            for fileName in removedNames where !stillReferenced.contains(fileName) {
                let source = directory.appendingPathComponent(fileName)
                guard manager.fileExists(atPath: source.path) else { continue }
                let holding = Self.holdingURL(for: fileName)
                try Self.moveToHolding(at: source, to: holding, manager: manager)
                edit.removed.append(FileMove(from: source.standardizedFileURL, to: holding))
            }
            try AssetJSONValue.writeObject(after, to: directory)
            return (edit, [])
        }
        if let edit = outcome.0 {
            try await commitContentsEdit(edit, name: name)
            return .applied
        }
        if !outcome.1.isEmpty {
            return .needsConfirmation(removedFiles: outcome.1.map { directory.appendingPathComponent($0) })
        }
        return .applied
    }

    nonisolated static func offMain<T>(_ work: @escaping @Sendable () throws -> T) async throws -> T where T: Sendable {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }

    nonisolated static func applyContentsEdit(_ edit: ContentsEdit, useAfter: Bool) async throws {
        try await offMain {
            let manager = FileManager.default
            try AssetJSONValue.writeObject(useAfter ? edit.after : edit.before, to: edit.directory)
            if useAfter {
                for move in edit.removed {
                    try moveIfExists(from: move.from, to: move.to, manager: manager)
                }
                for move in edit.added {
                    try moveIfExists(from: move.to, to: move.from, manager: manager)
                }
            } else {
                for move in edit.added {
                    try moveIfExists(from: move.from, to: move.to, manager: manager)
                }
                for move in edit.removed {
                    try moveIfExists(from: move.to, to: move.from, manager: manager)
                }
            }
        }
    }

    nonisolated static func moveToHolding(at source: URL, to destination: URL, manager: FileManager) throws {
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: source, to: destination)
    }

    nonisolated static func moveIfExists(from: URL, to: URL, manager: FileManager = .default) throws {
        guard manager.fileExists(atPath: from.path) else { return }
        try moveItem(at: from, to: to, manager: manager)
    }

    nonisolated static func moveItem(at source: URL, to destination: URL) throws {
        try moveItem(at: source, to: destination, manager: .default)
    }

    nonisolated static func moveItem(at source: URL, to destination: URL, manager: FileManager) throws {
        guard manager.fileExists(atPath: source.path) else {
            throw AssetCatalogEditorError.notFound(source.path)
        }
        guard !manager.fileExists(atPath: destination.path) else {
            throw AssetCatalogEditorError.collision(destination.path)
        }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: source, to: destination)
    }

    nonisolated static func holdingURL(for fileName: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("QuillAssetCatalogUndo", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    nonisolated static func readObject(at directory: URL) throws -> [String: AssetJSONValue] {
        if let object = try AssetJSONValue.loadObject(at: directory) {
            return object
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AssetCatalogEditorError.notFound(directory.path)
        }
        return ["info": .object(AssetJSONValue.defaultInfo)]
    }

    nonisolated static func siblingDisplayNames(in folder: URL) throws -> Set<String> {
        let manager = FileManager.default
        let entries = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        var names: Set<String> = []
        for entry in entries {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            names.insert(AssetCatalog.displayName(forDirectoryAt: entry).lowercased())
        }
        return names
    }

    nonisolated static func validatedDisplayName(_ raw: String, suffix: String) throws -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !suffix.isEmpty, name.lowercased().hasSuffix("." + suffix.lowercased()) {
            name = String(name.dropLast(suffix.count + 1))
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !name.isEmpty else { throw AssetCatalogEditorError.emptyName }
        let invalidCharacters = CharacterSet(charactersIn: "/:\\")
        guard !name.hasPrefix("."), name != "..",
              name.rangeOfCharacter(from: invalidCharacters) == nil,
              name.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) else {
            throw AssetCatalogEditorError.invalidName(raw)
        }
        return name
    }

    nonisolated static func uniqueDisplayName(base: String, taken: Set<String>) -> String {
        if !taken.contains(base.lowercased()) { return base }
        var attempt = 1
        while taken.contains("\(base) \(attempt)".lowercased()) {
            attempt += 1
        }
        return "\(base) \(attempt)"
    }

    nonisolated static func numberedFileName(_ fileName: String, attempt: Int) -> String {
        let url = URL(fileURLWithPath: fileName)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        return ext.isEmpty ? "\(stem) \(attempt)" : "\(stem) \(attempt).\(ext)"
    }

    nonisolated static func describe(_ slot: AssetImageSlot) -> String {
        "\(slot.idiom) \(slot.scale ?? "1x")\(slot.dark ? " dark" : "")"
    }

    nonisolated static func entryObjects(_ object: [String: AssetJSONValue], key: String) -> [[String: AssetJSONValue]] {
        (object[key]?.arrayValue ?? []).map { $0.objectValue ?? [:] }
    }

    nonisolated static func referencedFileNames(in object: [String: AssetJSONValue]) -> Set<String> {
        var names: Set<String> = []
        for key in ["images", "colors"] {
            for entry in entryObjects(object, key: key) {
                if let fileName = entry["filename"]?.stringValue {
                    names.insert(fileName)
                }
            }
        }
        return names
    }

    nonisolated static func isDarkEntry(_ entry: [String: AssetJSONValue]) -> Bool {
        guard let appearances = entry["appearances"]?.arrayValue else { return false }
        return appearances.contains {
            $0.objectValue?["appearance"]?.stringValue == "luminosity"
                && $0.objectValue?["value"]?.stringValue == "dark"
        }
    }

    nonisolated static func withDarkAppearance(_ entry: [String: AssetJSONValue]) -> [String: AssetJSONValue] {
        var result = entry
        var appearances = (entry["appearances"]?.arrayValue ?? []).filter {
            $0.objectValue?["appearance"]?.stringValue != "luminosity"
        }
        appearances.append(.object(["appearance": .string("luminosity"), "value": .string("dark")]))
        result["appearances"] = .array(appearances)
        return result
    }

    nonisolated static func entryIdiom(_ entry: [String: AssetJSONValue]) -> String {
        entry["idiom"]?.stringValue ?? "universal"
    }

    nonisolated static func entryScale(_ entry: [String: AssetJSONValue]) -> String {
        (entry["scale"]?.stringValue ?? "1x").lowercased()
    }

    nonisolated static func matchesImageSlot(_ entry: [String: AssetJSONValue], _ slot: AssetImageSlot) -> Bool {
        entryIdiom(entry) == slot.idiom
            && entryScale(entry) == (slot.scale ?? "1x").lowercased()
            && isDarkEntry(entry) == slot.dark
    }

    nonisolated static func matchesColorSlot(_ entry: [String: AssetJSONValue], _ slot: AssetColorSlot) -> Bool {
        entryIdiom(entry) == slot.idiom && isDarkEntry(entry) == slot.dark
    }

    nonisolated static func imageSlotIndex(in object: [String: AssetJSONValue], slot: AssetImageSlot) -> Int? {
        entryObjects(object, key: "images").firstIndex { matchesImageSlot($0, slot) }
    }

    nonisolated static func settingProperty(_ object: [String: AssetJSONValue], key: String, value: AssetJSONValue?) -> [String: AssetJSONValue] {
        var result = object
        var properties = object["properties"]?.objectValue ?? [:]
        if let value {
            properties[key] = value
        } else {
            properties.removeValue(forKey: key)
        }
        if properties.isEmpty {
            result.removeValue(forKey: "properties")
        } else {
            result["properties"] = .object(properties)
        }
        return result
    }

    nonisolated static func transformImageAppearances(_ object: [String: AssetJSONValue], dark: Bool) -> ([String: AssetJSONValue], [String]) {
        var entries = entryObjects(object, key: "images")
        guard !entries.isEmpty else { return (object, []) }
        var removed: [String] = []
        if dark {
            let light = entries.filter { !isDarkEntry($0) }
            var clones: [[String: AssetJSONValue]] = []
            for entry in light {
                let hasCounterpart = entries.contains { candidate in
                    isDarkEntry(candidate)
                        && entryIdiom(candidate) == entryIdiom(entry)
                        && entryScale(candidate) == entryScale(entry)
                        && candidate["size"]?.stringValue == entry["size"]?.stringValue
                        && candidate["platform"]?.stringValue == entry["platform"]?.stringValue
                }
                if !hasCounterpart {
                    var clone = withDarkAppearance(entry)
                    clone.removeValue(forKey: "filename")
                    clones.append(clone)
                }
            }
            entries.append(contentsOf: clones)
        } else {
            removed = entries.filter(isDarkEntry).compactMap { $0["filename"]?.stringValue }
            entries = entries.filter { !isDarkEntry($0) }
        }
        var result = object
        result["images"] = .array(entries.map(AssetJSONValue.object))
        return (result, removed)
    }

    nonisolated static func transformColorAppearances(_ object: [String: AssetJSONValue], dark: Bool) -> ([String: AssetJSONValue], [String]) {
        var entries = entryObjects(object, key: "colors")
        guard !entries.isEmpty else { return (object, []) }
        if dark {
            let light = entries.filter { !isDarkEntry($0) }
            var clones: [[String: AssetJSONValue]] = []
            for entry in light {
                let hasCounterpart = entries.contains { isDarkEntry($0) && entryIdiom($0) == entryIdiom(entry) }
                if !hasCounterpart {
                    clones.append(withDarkAppearance(entry))
                }
            }
            entries.append(contentsOf: clones)
        } else {
            entries = entries.filter { !isDarkEntry($0) }
        }
        var result = object
        result["colors"] = .array(entries.map(AssetJSONValue.object))
        return (result, [])
    }

    nonisolated static func transformImageScales(_ object: [String: AssetJSONValue], single: Bool) -> ([String: AssetJSONValue], [String]) {
        let entries = entryObjects(object, key: "images")
        guard !entries.isEmpty else { return (object, []) }
        var removed: [String] = []
        func scaleRank(_ entry: [String: AssetJSONValue]) -> Int {
            switch entryScale(entry) {
            case "3x": return 3
            case "2x": return 2
            default: return 1
            }
        }
        func groupTransform(_ group: [[String: AssetJSONValue]]) -> [[String: AssetJSONValue]] {
            if single {
                let sorted = group.sorted { scaleRank($0) < scaleRank($1) }
                guard let first = sorted.first else { return [] }
                var kept = first
                kept.removeValue(forKey: "scale")
                for dropped in sorted.dropFirst() {
                    if let fileName = dropped["filename"]?.stringValue {
                        removed.append(fileName)
                    }
                }
                return [kept]
            }
            if group.contains(where: { $0["scale"] != nil }) {
                return group
            }
            guard let only = group.first else { return [] }
            return ["1x", "2x", "3x"].map { scale in
                var entry = only
                entry["scale"] = .string(scale)
                if scale != "1x" {
                    entry.removeValue(forKey: "filename")
                }
                return entry
            }
        }
        var resultEntries: [[String: AssetJSONValue]] = []
        var emittedLight = false
        var emittedDark = false
        for entry in entries {
            let universal = entryIdiom(entry) == "universal"
            let dark = isDarkEntry(entry)
            if !universal {
                resultEntries.append(entry)
            } else if dark {
                if !emittedDark {
                    resultEntries.append(contentsOf: groupTransform(entries.filter { entryIdiom($0) == "universal" && isDarkEntry($0) }))
                    emittedDark = true
                }
            } else if !emittedLight {
                resultEntries.append(contentsOf: groupTransform(entries.filter { entryIdiom($0) == "universal" && !isDarkEntry($0) }))
                emittedLight = true
            }
        }
        var result = object
        result["images"] = .array(resultEntries.map(AssetJSONValue.object))
        return (result, removed)
    }

    nonisolated static func normalizedColorSpace(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "srgb": return "srgb"
        case "display-p3", "p3": return "display-p3"
        default: return nil
        }
    }

    nonisolated static func componentString(_ value: Double) -> String {
        let clamped = min(max(value, 0), 1)
        let scaled = clamped * 255
        if abs(scaled - scaled.rounded()) < 1e-9 {
            return String(format: "0x%02X", Int(scaled.rounded()))
        }
        return String(format: "%.3f", clamped)
    }
}

private final class RefBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

extension AssetCatalog {
    func jsonObject() -> [String: Any] {
        folderJSON(root)
    }

    private func folderJSON(_ folder: Folder) -> [String: Any] {
        [
            "type": "folder",
            "name": folder.name,
            "path": folder.url.standardizedFileURL.path,
            "id": folder.id,
            "providesNamespace": folder.providesNamespace,
            "folders": folder.folders.map { folderJSON($0) },
            "assets": folder.assets.map { assetJSON($0) },
        ]
    }

    private func assetJSON(_ asset: Asset) -> [String: Any] {
        var images: [[String: Any]] = []
        for image in asset.images {
            var entry: [String: Any] = [
                "id": image.id,
                "idiom": image.idiom ?? NSNull(),
                "scale": image.scale ?? NSNull(),
                "appearance": image.appearance ?? NSNull(),
                "dark": image.appearance == "dark",
                "size": image.size ?? NSNull(),
                "platform": image.platform ?? NSNull(),
                "filename": image.filename ?? NSNull(),
            ]
            entry["url"] = image.url?.path ?? NSNull()
            images.append(entry)
        }
        var colors: [[String: Any]] = []
        for color in asset.colors {
            colors.append([
                "id": color.id,
                "red": color.red,
                "green": color.green,
                "blue": color.blue,
                "alpha": color.alpha,
                "hex": color.hex,
                "appearance": color.appearance ?? NSNull(),
                "dark": color.appearance == "dark",
                "colorSpace": color.colorSpace ?? NSNull(),
                "systemColorName": color.systemColorName ?? NSNull(),
            ])
        }
        return [
            "type": "asset",
            "name": asset.name,
            "path": asset.url.standardizedFileURL.path,
            "id": asset.id,
            "kind": asset.kind.rawValue,
            "setExtension": asset.setExtension,
            "editable": asset.isEditable,
            "readOnly": asset.isReadOnly,
            "hasDarkAppearance": asset.hasDarkAppearance,
            "imageScalesMode": asset.imageScalesMode,
            "renderAs": asset.renderAs ?? NSNull(),
            "preservesVectorRepresentation": asset.preservesVectorRepresentation,
            "images": images,
            "colors": colors,
            "files": asset.files.map(\.lastPathComponent),
        ]
    }
}