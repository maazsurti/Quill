import Foundation

final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) -> [String] {
        lock.withLock {
            buffer.append(data)
            guard let lastNewline = buffer.lastIndex(of: Constants.newline) else {
                return []
            }
            let complete = buffer[buffer.startIndex..<lastNewline]
            buffer = Data(buffer[buffer.index(after: lastNewline)...])
            return Self.split(complete)
        }
    }

    func flush() -> [String] {
        lock.withLock {
            defer {
                buffer.removeAll()
            }
            return buffer.isEmpty ? [] : Self.split(buffer)
        }
    }

    private static func split(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
    }
}

final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var isAtEndOfFile = false
    private var status: Int32?
    private var isFinished = false

    func markEndOfFile() -> Int32? {
        lock.withLock {
            isAtEndOfFile = true
            return status
        }
    }

    func markExited(_ status: Int32) -> Bool {
        lock.withLock {
            self.status = status
            return isAtEndOfFile
        }
    }

    func claimFinish() -> Bool {
        lock.withLock {
            defer {
                isFinished = true
            }
            return isFinished == false
        }
    }
}

final class CaptureState: @unchecked Sendable {
    private let lock = NSLock()
    private var output = Data()
    private var error = Data()
    private var isOutputFinished = false
    private var isErrorFinished = false
    private var status: Int32?
    private var isResumed = false
    private var continuation: CheckedContinuation<ProcessResult, Never>?

    func install(_ continuation: CheckedContinuation<ProcessResult, Never>) {
        lock.withLock {
            self.continuation = continuation
        }
    }

    func appendOutput(_ data: Data) {
        lock.withLock {
            output.append(data)
        }
    }

    func appendError(_ data: Data) {
        lock.withLock {
            error.append(data)
        }
    }

    func finishOutput() {
        lock.withLock { isOutputFinished = true }
        deliver(force: false)
    }

    func finishError() {
        lock.withLock { isErrorFinished = true }
        deliver(force: false)
    }

    func exited(_ status: Int32) {
        lock.withLock { self.status = status }
        deliver(force: false)
    }

    func fail(_ message: String) {
        lock.withLock {
            if error.isEmpty {
                error = Data(message.utf8)
            } else {
                error.append(Data(("\n" + message).utf8))
            }
            isOutputFinished = true
            isErrorFinished = true
        }
        deliver(force: true)
    }

    func abandon() {
        deliver(force: true)
    }

    private func deliver(force: Bool) {
        let pending: (CheckedContinuation<ProcessResult, Never>, ProcessResult)? = lock.withLock {
            guard isResumed == false else { return nil }
            guard force || (isOutputFinished && isErrorFinished && status != nil) else { return nil }
            guard let continuation else { return nil }
            isResumed = true
            self.continuation = nil
            let result = ProcessResult(
                status: status ?? -1,
                output: String(decoding: output, as: UTF8.self),
                errorOutput: String(decoding: error, as: UTF8.self)
            )
            return (continuation, result)
        }
        if let pending {
            pending.0.resume(returning: pending.1)
        }
    }
}

private enum Constants {
    static let newline = UInt8(ascii: "\n")
}
