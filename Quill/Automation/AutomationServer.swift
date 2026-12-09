#if QUILL_AUTOMATION
import AppKit
import Darwin
import Foundation

@MainActor
final class AutomationServer {
    static let shared = AutomationServer()

    private var listener: AutomationListener?

    static var socketURL: URL {
        BuildService.applicationSupportDirectory.appendingPathComponent("quillctl.sock")
    }

    func start() {
        guard listener == nil else { return }
        let path = Self.socketURL.path
        try? FileManager.default.createDirectory(
            at: Self.socketURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { bytes in
                for (index, byte) in path.utf8.enumerated() {
                    bytes[index] = CChar(bitPattern: byte)
                }
                bytes[path.utf8.count] = 0
            }
        }

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        chmod(path, 0o600)

        let listener = AutomationListener(fd: fd)
        listener.start()
        self.listener = listener
    }
}

final class AutomationListener: @unchecked Sendable {
    private let fd: Int32
    private let queue = DispatchQueue(label: "app.quill.quillctl.listener")
    private var source: DispatchSourceRead?
    private var connections: [ObjectIdentifier: AutomationConnection] = [:]

    init(fd: Int32) {
        self.fd = fd
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptConnections()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        source.resume()
        self.source = source
    }

    private func acceptConnections() {
        while true {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            _ = fcntl(client, F_SETFL, O_NONBLOCK)
            var noSignal: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            let queue = self.queue
            let connection = AutomationConnection(fd: client, queue: queue)
            connections[ObjectIdentifier(connection)] = connection
            connection.onClose = { [weak self, weak connection] in
                guard let connection else { return }
                self?.connections.removeValue(forKey: ObjectIdentifier(connection))
            }
            connection.start()
        }
    }
}

final class AutomationConnection: @unchecked Sendable {
    var onClose: (() -> Void)?

    private let fd: Int32
    private let queue: DispatchQueue
    private var buffer = Data()
    private var source: DispatchSourceRead?
    private var closed = false

    init(fd: Int32, queue: DispatchQueue) {
        self.fd = fd
        self.queue = queue
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drain()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        self.source = source
        source.resume()
    }

    private func drain() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = read(fd, &chunk, chunk.count)
        if count < 0 {
            if errno == EAGAIN || errno == EWOULDBLOCK { return }
            finish()
            return
        }
        if count == 0 {
            finish()
            return
        }
        buffer.append(chunk, count: count)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            DispatchQueue.main.async {
                Task { @MainActor in
                    let response = await AutomationDispatcher.response(for: line)
                    self.queue.async {
                        self.send(response)
                    }
                }
            }
        }
    }

    private func send(_ data: Data) {
        guard !closed, !data.isEmpty else { return }
        var payload = data
        payload.append(0x0A)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base.advanced(by: offset), raw.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&descriptor, 1, 5000) <= 0 { return }
                    continue
                }
                return
            }
        }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        source?.cancel()
        source = nil
        onClose?()
    }
}
#endif
