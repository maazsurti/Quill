import Darwin
import Foundation

public final class ProcessHandle: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var cancelled = false

    init(process: Process) {
        self.process = process
    }

    static func terminateAllRunning() {
        for handle in LiveHandles.shared.all() {
            handle.terminateTree()
        }
    }

    public var isRunning: Bool {
        process.isRunning
    }

    public var processIdentifier: Int32 {
        process.processIdentifier
    }

    public var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    public func cancel(gracePeriod: TimeInterval = 5) {
        lock.withLock {
            cancelled = true
        }
        guard process.isRunning else {
            return
        }
        ProcessTree.signal(pid: process.processIdentifier, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + gracePeriod) { [self] in
            guard process.isRunning else { return }
            ProcessTree.signal(pid: process.processIdentifier, SIGTERM)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + gracePeriod * 2) { [self] in
            guard process.isRunning else { return }
            ProcessTree.signal(pid: process.processIdentifier, SIGKILL)
        }
    }

    func track(_ tool: String) {
        guard Self.trackedTools.contains(tool) else { return }
        LiveHandles.shared.add(self)
    }

    private static let trackedTools: Set<String> = ["simctl", "devicectl"]

    public func terminateTree() {
        lock.withLock {
            cancelled = true
        }
        guard process.isRunning else {
            return
        }
        let pid = process.processIdentifier
        ProcessTree.signal(pid: pid, SIGTERM)
        for _ in 0..<Constants.waitAttempts {
            guard process.isRunning || ProcessTree.descendants(of: pid).isEmpty == false else { return }
            usleep(Constants.waitInterval)
        }
        ProcessTree.signal(pid: pid, SIGKILL)
    }
}

private final class LiveHandles: @unchecked Sendable {
    static let shared = LiveHandles()

    private let lock = NSLock()
    private let handles = NSHashTable<ProcessHandle>.weakObjects()

    func add(_ handle: ProcessHandle) {
        lock.withLock { handles.add(handle) }
    }

    func all() -> [ProcessHandle] {
        lock.withLock { handles.allObjects }
    }
}

enum ProcessTree {
    static func signal(pid: pid_t, _ signal: Int32) {
        for child in descendants(of: pid) where child != pid {
            kill(child, signal)
        }
        kill(pid, signal)
    }

    static func descendants(of pid: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var pending: [pid_t] = [pid]
        while let current = pending.popLast() {
            for child in children(of: current) where child > 0 {
                result.append(child)
                pending.append(child)
            }
        }
        return result
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: Constants.childCapacity)
        let count = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return Array(buffer.prefix(Int(count)))
    }
}

private enum Constants {
    static let childCapacity = 512
    static let waitAttempts = 50
    static let waitInterval: useconds_t = 20_000
}
