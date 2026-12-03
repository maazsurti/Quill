import Darwin
import Foundation

public final class ProcessHandle: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var cancelled = false

    init(process: Process) {
        self.process = process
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
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + gracePeriod) { [self] in
            guard process.isRunning else { return }
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + gracePeriod * 2) { [self] in
            guard process.isRunning else { return }
            kill(process.processIdentifier, SIGKILL)
        }
    }
}
