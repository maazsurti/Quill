import Foundation

public struct RPCError: Error, Sendable {
    public let code: Int
    public let message: String
}

final class RPCConnection: @unchecked Sendable {
    private let process: Process
    private let input: FileHandle
    private let output: FileHandle
    private let lock = NSLock()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
    private var framer = MessageFramer()
    private var closed = false
    private var notificationHandler: (@Sendable (String, Data) -> Void)?
    private var terminationHandler: (@Sendable () -> Void)?

    init(executable: URL, arguments: [String], directory: URL, logURL: URL?) throws {
        let process = Process()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        if let logURL {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: logURL) {
                stderrPipe.fileHandleForReading.readabilityHandler = { source in
                    let data = source.availableData
                    if data.isEmpty {
                        source.readabilityHandler = nil
                        return
                    }
                    try? handle.write(contentsOf: data)
                }
            } else {
                stderrPipe.fileHandleForReading.readabilityHandler = { source in
                    _ = source.availableData
                }
            }
        } else {
            stderrPipe.fileHandleForReading.readabilityHandler = { source in
                _ = source.availableData
            }
        }

        self.process = process
        self.input = stdinPipe.fileHandleForWriting
        self.output = stdoutPipe.fileHandleForReading
    }

    func start(
        notificationHandler: @escaping @Sendable (String, Data) -> Void,
        terminationHandler: @escaping @Sendable () -> Void
    ) throws {
        self.notificationHandler = notificationHandler
        self.terminationHandler = terminationHandler
        process.terminationHandler = { [weak self] _ in
            self?.finishPending()
            self?.terminationHandler?()
        }
        try process.run()
        output.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                self.finishPending()
                return
            }
            self.consume(data)
        }
    }

    var isRunning: Bool { process.isRunning }

    var pendingRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.count
    }

    func request(_ method: String, params: Data?) async throws -> Data {
        let id = allocateID()
        var payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params {
            payload["params"] = try? JSONSerialization.jsonObject(with: params)
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if closed {
                    lock.unlock()
                    continuation.resume(throwing: RPCError(code: -1, message: "Connection closed"))
                    return
                }
                pending[id] = continuation
                lock.unlock()
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    self?.timeoutRequest(id)
                }
                do {
                    try write(MessageFramer.encode(data))
                } catch {
                    lock.lock()
                    pending[id] = nil
                    lock.unlock()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            Task { await self.notify("$/cancelRequest", params: ["id": id]) }
        }
    }

    private func timeoutRequest(_ id: Int) {
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        lock.unlock()
        guard let continuation else { return }
        continuation.resume(throwing: RPCError(code: -2, message: "Request timed out"))
        Task { await notify("$/cancelRequest", params: ["id": id]) }
    }

    func sendNotification(_ method: String, params: Data) async throws {
        var payload: [String: Any] = ["jsonrpc": "2.0", "method": method]
        payload["params"] = try JSONSerialization.jsonObject(with: params)
        let data = try JSONSerialization.data(withJSONObject: payload)
        try write(MessageFramer.encode(data))
    }

    func notify(_ method: String, params: [String: Any]? = nil) async {
        var payload: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params {
            payload["params"] = params
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        try? write(MessageFramer.encode(data))
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
    }

    private func allocateID() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let id = nextID
        nextID += 1
        return id
    }

    private func write(_ data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        try input.write(contentsOf: data)
    }

    private func consume(_ data: Data) {
        lock.lock()
        framer.append(data)
        var messages: [Data] = []
        while let message = framer.next() {
            messages.append(message)
        }
        lock.unlock()

        for message in messages {
            dispatch(message)
        }
    }

    private func dispatch(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let id = object["id"] as? Int, object["method"] == nil {
            lock.lock()
            let continuation = pending.removeValue(forKey: id)
            lock.unlock()
            guard let continuation else { return }
            if let error = object["error"] as? [String: Any] {
                let code = error["code"] as? Int ?? -1
                let message = error["message"] as? String ?? "Unknown error"
                continuation.resume(throwing: RPCError(code: code, message: message))
            } else {
                let result = object["result"] ?? NSNull()
                let body = (try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed]))
                    ?? Data("null".utf8)
                continuation.resume(returning: body)
            }
            return
        }

        if let method = object["method"] as? String, let id = object["id"] as? Int {
            let result: Any
            if method == "workspace/configuration",
               let params = object["params"] as? [String: Any],
               let items = params["items"] as? [Any] {
                result = items.map { _ in NSNull() }
            } else {
                result = NSNull()
            }
            let response = ["jsonrpc": "2.0", "id": id, "result": result] as [String: Any]
            if let data = try? JSONSerialization.data(withJSONObject: response) {
                try? write(MessageFramer.encode(data))
            }
            return
        }

        guard let method = object["method"] as? String else { return }
        let params = object["params"].flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        notificationHandler?(method, params)
    }

    private func finishPending() {
        lock.lock()
        closed = true
        let continuations = pending
        pending.removeAll()
        lock.unlock()
        for (_, continuation) in continuations {
            continuation.resume(throwing: RPCError(code: -1, message: "Server exited"))
        }
    }
}
