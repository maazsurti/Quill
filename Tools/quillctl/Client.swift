import Darwin
import Foundation

struct CLIError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

struct QuillClient {
    let bundleID: String

    func send(command: String, arguments: [String: Any]) throws -> Any {
        let path = Self.socketPath(bundleID: bundleID)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw CLIError("Could not create a socket.")
        }
        defer { close(fd) }

        var noSignal: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            throw CLIError("The socket path is too long: \(path)")
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { bytes in
                for (index, byte) in path.utf8.enumerated() {
                    bytes[index] = CChar(bitPattern: byte)
                }
                bytes[path.utf8.count] = 0
            }
        }

        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw CLIError("The Quill instance \(bundleID) is not running (no socket at \(path)).")
        }

        var timeout = timeval(tv_sec: 60, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let request = try JSONSerialization.data(
            withJSONObject: ["command": command, "arguments": arguments]
        )
        var payload = request
        payload.append(0x0A)
        try writeAll(payload, to: fd)

        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !response.contains(0x0A) {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                response.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                throw CLIError("The Quill instance did not answer in time.")
            } else {
                throw CLIError("Reading from the Quill instance failed.")
            }
        }
        guard !response.isEmpty else {
            throw CLIError("The Quill instance closed the connection without an answer.")
        }

        guard let object = try JSONSerialization.jsonObject(with: response) as? [String: Any] else {
            throw CLIError("The Quill instance sent an invalid answer.")
        }
        if object["ok"] as? Bool == true {
            return object["result"] ?? NSNull()
        }
        throw CLIError(object["error"] as? String ?? "The Quill instance reported an error.")
    }

    static func socketPath(bundleID: String) -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let isE2E = bundleID == "app.quill.Quill.e2e" || bundleID.hasPrefix("app.quill.Quill.e2e.")
        let folder = isE2E ? bundleID : "Quill"
        return base.appendingPathComponent(folder).appendingPathComponent("quillctl.sock").path
    }

    private func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base.advanced(by: offset), raw.count - offset)
                guard written > 0 else {
                    throw CLIError("Writing to the Quill instance failed.")
                }
                offset += written
            }
        }
    }
}
