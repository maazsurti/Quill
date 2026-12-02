import Foundation

public enum ProcessError: Error, Sendable, Equatable {
    case nonZeroExit(code: Int32, lastLines: [String])
}

extension ProcessError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .nonZeroExit(code, lastLines):
            let tail = lastLines.suffix(20).joined(separator: "\n")
            return tail.isEmpty
                ? "Process exited with code \(code)."
                : "Process exited with code \(code).\n\(tail)"
        }
    }
}

private final class LineSink: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var tail: [String] = []
    private let limit: Int
    private let emit: @Sendable (String) -> Void

    init(limit: Int = 40, emit: @escaping @Sendable (String) -> Void) {
        self.limit = limit
        self.emit = emit
    }

    func append(_ chunk: Data) {
        var lines: [String] = []
        lock.lock()
        buffer.append(chunk)
        while let index = buffer.firstIndex(of: 0x0A) {
            let slice = buffer[buffer.startIndex..<index]
            buffer.removeSubrange(buffer.startIndex...index)
            if let text = String(data: slice, encoding: .utf8) {
                lines.append(text.hasSuffix("\r") ? String(text.dropLast()) : text)
            }
        }
        lock.unlock()
        for line in lines { publish(line) }
    }

    func flush() {
        lock.lock()
        let slice = buffer
        buffer.removeAll()
        lock.unlock()
        guard !slice.isEmpty, let text = String(data: slice, encoding: .utf8) else { return }
        publish(text)
    }

    private func publish(_ line: String) {
        lock.lock()
        tail.append(line)
        if tail.count > limit { tail.removeFirst(tail.count - limit) }
        lock.unlock()
        emit(line)
    }

    var lastLines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return tail
    }
}

private final class DataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class ProcessSupervisor: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var stopRequested = false

    init(process: Process) {
        self.process = process
    }

    func requestStop() {
        lock.lock()
        if stopRequested {
            lock.unlock()
            return
        }
        stopRequested = true
        lock.unlock()
        guard process.isRunning else { return }
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
            guard process.isRunning else { return }
            kill(process.processIdentifier, SIGTERM)
        }
    }
}

private func waitForExit(_ process: Process) {
    while process.isRunning {
        Thread.sleep(forTimeInterval: 0.02)
    }
}

public enum ProcessRunner {
    public static func stream(
        _ arguments: [String],
        executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"),
        currentDirectory: URL? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream(bufferingPolicy: .unbounded) { continuation in
            let outPipe = Pipe()
            let errPipe = Pipe()
            let sink = LineSink { continuation.yield($0) }

            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = currentDirectory
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            let supervisor = ProcessSupervisor(process: process)
            do {
                try process.run()
            } catch {
                continuation.finish(
                    throwing: ProcessError.nonZeroExit(code: -1, lastLines: [error.localizedDescription])
                )
                return
            }
            continuation.onTermination = { _ in supervisor.requestStop() }

            let readers = DispatchGroup()
            for pipe in [outPipe, errPipe] {
                readers.enter()
                DispatchQueue.global().async {
                    defer { readers.leave() }
                    let handle = pipe.fileHandleForReading
                    while true {
                        let chunk = handle.availableData
                        guard !chunk.isEmpty else { return }
                        sink.append(chunk)
                    }
                }
            }

            DispatchQueue.global().async {
                waitForExit(process)
                _ = readers.wait(timeout: .now() + 2)
                sink.flush()
                let code = process.terminationStatus
                if code == 0 {
                    continuation.finish()
                } else {
                    continuation.finish(
                        throwing: ProcessError.nonZeroExit(code: code, lastLines: sink.lastLines)
                    )
                }
            }
        }
    }

    public static func run(
        _ arguments: [String],
        executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"),
        currentDirectory: URL? = nil
    ) async throws -> String {
        let result = try await Task.detached(priority: .userInitiated) {
            try collect(arguments, executable: executable, currentDirectory: currentDirectory)
        }.value
        guard result.status == 0 else {
            throw ProcessError.nonZeroExit(code: result.status, lastLines: result.lastLines)
        }
        return result.stdout
    }

    private struct Collected: Sendable {
        let stdout: String
        let status: Int32
        let lastLines: [String]
    }

    private static func collect(
        _ arguments: [String],
        executable: URL,
        currentDirectory: URL?
    ) throws -> Collected {
        let outPipe = Pipe()
        let errPipe = Pipe()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return Collected(
                stdout: "",
                status: -1,
                lastLines: [error.localizedDescription]
            )
        }

        let outSink = LineSink(limit: 400) { _ in }
        let errSink = LineSink(limit: 400) { _ in }
        let outBuffer = DataBuffer()

        let readers = DispatchGroup()
        readers.enter()
        DispatchQueue.global().async {
            defer { readers.leave() }
            let handle = outPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                outSink.append(chunk)
                outBuffer.append(chunk)
            }
        }
        readers.enter()
        DispatchQueue.global().async {
            defer { readers.leave() }
            let handle = errPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                errSink.append(chunk)
            }
        }

        waitForExit(process)
        _ = readers.wait(timeout: .now() + 2)
        outSink.flush()
        errSink.flush()

        let stdout = String(data: outBuffer.data, encoding: .utf8) ?? ""
        let tail = errSink.lastLines.isEmpty ? outSink.lastLines : errSink.lastLines
        return Collected(stdout: stdout, status: process.terminationStatus, lastLines: tail)
    }
}
