import Foundation

struct FinderSnapshot: Sendable {
    let files: [FinderFile]
    let alphabetical: [FinderFile]
}

struct FinderIndex: Sendable {
    let files: [FinderFile]
    let alphabetical: [FinderFile]

    static func build(root: URL, dependencies: [PackageDependency]) -> FinderIndex {
        let files = FileFinder.files(root: root, dependencies: dependencies)
        return FinderIndex(files: files, alphabetical: FuzzyMatcher.sorted(files))
    }

    func snapshot(scope: FinderScope?) -> FinderSnapshot {
        guard let scope else {
            return FinderSnapshot(files: alphabetical, alphabetical: alphabetical)
        }
        let scoped = alphabetical.filter { scope.contains($0) }
        return FinderSnapshot(files: scoped, alphabetical: scoped)
    }
}

@MainActor
final class FinderIndexStore {
    private(set) var snapshot: FinderSnapshot?
    var onUpdate: (() -> Void)?

    private var root: URL?
    private var dependencies: [PackageDependency] = []
    private var container: XcodeContainer?
    private var scheme: String?
    private var index: FinderIndex?
    private var scope: FinderScope?
    private var scopeResolved = false
    private var indexTask: Task<Void, Never>?
    private var scopeTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private var rebuildPending = false
    private var watcher: FinderFolderWatcher?

    func prepare(root: URL, dependencies: [PackageDependency], container: XcodeContainer?, scheme: String?) {
        if self.root != root {
            self.root = root
            index = nil
            snapshot = nil
            scopeResolved = false
            indexTask?.cancel()
            indexTask = nil
            scopeTask?.cancel()
            scopeTask = nil
            rebuildPending = false
            startWatcher(root)
        }

        if self.dependencies != dependencies {
            self.dependencies = dependencies
            rebuild()
        } else if index == nil, indexTask == nil {
            rebuild()
        }

        if self.container != container || self.scheme != scheme {
            self.container = container
            self.scheme = scheme
            resolveScope()
        } else if !scopeResolved, scopeTask == nil {
            resolveScope()
        }
    }

    func update(container: XcodeContainer?, scheme: String?) {
        guard self.container != container || self.scheme != scheme else { return }
        self.container = container
        self.scheme = scheme
        resolveScope()
    }

    private func rebuild() {
        guard let root else { return }
        if indexTask != nil {
            rebuildPending = true
            return
        }
        let dependencies = self.dependencies
        indexTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                FinderIndex.build(root: root, dependencies: dependencies)
            }.value
            guard let self else { return }
            if Task.isCancelled {
                self.indexTask = nil
                return
            }
            self.index = built
            self.indexTask = nil
            self.updateSnapshot()
            if self.rebuildPending {
                self.rebuildPending = false
                self.rebuild()
            }
        }
    }

    private func resolveScope() {
        scopeTask?.cancel()
        scopeResolved = false
        let container = self.container
        let scheme = self.scheme
        scopeTask = Task { [weak self] in
            let resolved = await Task.detached(priority: .userInitiated) {
                FinderScope.resolve(container: container, scheme: scheme)
            }.value
            guard let self else { return }
            if Task.isCancelled {
                self.scopeTask = nil
                return
            }
            self.scope = resolved
            self.scopeResolved = true
            self.scopeTask = nil
            self.updateSnapshot()
        }
    }

    private func updateSnapshot() {
        guard let index, scopeResolved else {
            snapshot = nil
            onUpdate?()
            return
        }
        snapshot = index.snapshot(scope: scope)
        onUpdate?()
    }

    private func startWatcher(_ root: URL) {
        watcher?.stop()
        watcher = FinderFolderWatcher(root: root) { [weak self] _ in
            self?.fileSystemDidChange()
        }
    }

    private func fileSystemDidChange() {
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }
}

final class FinderFolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor ([String]) -> Void

    init(root: URL, onChange: @escaping @MainActor ([String]) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let paths = [root.path] as CFArray
        stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            folderWatcherCallback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            UInt32(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        )
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
    }

    deinit {
        stop()
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    @MainActor
    func notify(paths: [String]) {
        onChange(paths)
    }
}

private let folderWatcherCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
    guard let info else { return }
    let watcher = Unmanaged<FinderFolderWatcher>.fromOpaque(info).takeUnretainedValue()
    let rawPaths = eventPaths.assumingMemoryBound(to: UnsafeRawPointer.self)
    var paths: [String] = []
    paths.reserveCapacity(numEvents)
    for index in 0..<numEvents {
        let cString = rawPaths[index].assumingMemoryBound(to: CChar.self)
        paths.append(String(cString: cString))
    }
    Task { @MainActor in
        watcher.notify(paths: paths)
    }
}
