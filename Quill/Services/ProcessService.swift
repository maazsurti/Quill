import Darwin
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

public struct ProcessService: Sendable {
    public var developerDirectory: String?

    public init(developerDirectory: String? = nil) {
        self.developerDirectory = developerDirectory
    }

    public func stream(_ command: ProcessCommand) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        let process = makeProcess(command)
        let handle = ProcessHandle(process: process)
        handle.track(command.tool)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let (stream, continuation) = AsyncStream<ProcessOutput>.makeStream(bufferingPolicy: .unbounded)
        let splitter = LineSplitter()
        let state = StreamState()
        let reader = pipe.fileHandleForReading

        let finish: @Sendable (Int32) -> Void = { status in
            guard state.claimFinish() else {
                return
            }
            reader.readabilityHandler = nil
            let rest = splitter.flush()
            if rest.isEmpty == false {
                continuation.yield(.lines(rest))
            }
            continuation.yield(.exit(status: status))
            continuation.finish()
        }

        reader.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            guard data.isEmpty == false else {
                if let status = state.markEndOfFile() {
                    finish(status)
                }
                return
            }
            let lines = splitter.append(data)
            if lines.isEmpty == false {
                continuation.yield(.lines(lines))
            }
        }

        process.terminationHandler = { process in
            let status = process.terminationStatus
            if state.markExited(status) {
                finish(status)
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + Constants.pipeDrainTimeout) {
                    finish(status)
                }
            }
        }

        do {
            try process.run()
        } catch {
            reader.readabilityHandler = nil
            continuation.yield(.lines([error.localizedDescription]))
            continuation.yield(.exit(status: Constants.launchFailureStatus))
            continuation.finish()
            return (stream, handle)
        }
        try? pipe.fileHandleForWriting.close()

        continuation.onTermination = { reason in
            if case .cancelled = reason {
                handle.cancel()
            }
        }
        return (stream, handle)
    }

    public func run(_ command: ProcessCommand) async -> ProcessResult {
        let (stream, _) = stream(command)
        var lines: [String] = []
        var status = Constants.launchFailureStatus
        for await output in stream {
            switch output {
            case .lines(let batch):
                lines.append(contentsOf: batch)
            case .exit(let code):
                status = code
            }
        }
        return ProcessResult(status: status, output: lines.joined(separator: "\n"))
    }

    @discardableResult
    public func check(_ command: ProcessCommand) async throws -> String {
        let result = await run(command)
        guard result.succeeded else {
            throw ProcessError.nonZeroExit(code: result.status, lastLines: result.failureTail)
        }
        return result.output
    }

    public func capture(_ command: ProcessCommand) async -> ProcessResult {
        let process = makeProcess(command)
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        let state = CaptureState()
        let outputReader = outputPipe.fileHandleForReading
        let errorReader = errorPipe.fileHandleForReading

        outputReader.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            if data.isEmpty {
                fileHandle.readabilityHandler = nil
                state.finishOutput()
            } else {
                state.appendOutput(data)
            }
        }
        errorReader.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            if data.isEmpty {
                fileHandle.readabilityHandler = nil
                state.finishError()
            } else {
                state.appendError(data)
            }
        }

        return await withCheckedContinuation { continuation in
            state.install(continuation)
            process.terminationHandler = { process in
                let status = process.terminationStatus
                state.exited(status)
                DispatchQueue.global().asyncAfter(deadline: .now() + Constants.pipeDrainTimeout) {
                    state.abandon()
                }
            }
            do {
                try process.run()
                try? outputPipe.fileHandleForWriting.close()
                try? errorPipe.fileHandleForWriting.close()
            } catch {
                outputReader.readabilityHandler = nil
                errorReader.readabilityHandler = nil
                state.fail(error.localizedDescription)
            }
        }
    }

    @discardableResult
    public func stdout(_ command: ProcessCommand) async throws -> String {
        let result = await capture(command)
        guard result.succeeded else {
            throw ProcessError.nonZeroExit(code: result.status, lastLines: result.failureTail)
        }
        return result.output
    }

    private func makeProcess(_ command: ProcessCommand) -> Process {
        let process = Process()
        if command.tool.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: command.tool)
            process.arguments = command.arguments
        } else {
            process.executableURL = URL(fileURLWithPath: Constants.xcrun)
            process.arguments = [command.tool] + command.arguments
        }
        if let workingDirectory = command.workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        process.environment = environment(for: command)
        process.standardInput = FileHandle.nullDevice
        return process
    }

    private func environment(for command: ProcessCommand) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        var path = (environment[Constants.pathKey] ?? Constants.defaultPath)
            .split(separator: ":")
            .map(String.init)
        for extra in Constants.extraPaths.reversed() where path.contains(extra) == false {
            path.insert(extra, at: 0)
        }
        environment[Constants.pathKey] = path.joined(separator: ":")
        environment[Constants.unbufferedKey] = "YES"
        if let developerDirectory, developerDirectory.isEmpty == false {
            environment[Constants.developerDirKey] = developerDirectory
        } else if environment[Constants.developerDirKey]?.isEmpty == true {
            environment.removeValue(forKey: Constants.developerDirKey)
        }
        return environment.merging(command.environment) { _, new in new }
    }
}

private enum Constants {
    static let xcrun = "/usr/bin/xcrun"
    static let pathKey = "PATH"
    static let unbufferedKey = "NSUnbufferedIO"
    static let developerDirKey = "DEVELOPER_DIR"
    static let defaultPath = "/usr/bin:/bin:/usr/sbin:/sbin"
    static let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin"]
    static let pipeDrainTimeout: TimeInterval = 2
    static let launchFailureStatus: Int32 = -1
}
