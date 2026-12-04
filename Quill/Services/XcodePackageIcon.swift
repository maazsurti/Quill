import AppKit
import Foundation

final class XcodePackageIcon: @unchecked Sendable {
    static let shared = XcodePackageIcon()

    private let lock = NSLock()
    private var attempted = false
    private var cached: NSImage?

    func preload() {
        lock.lock()
        guard !attempted else {
            lock.unlock()
            return
        }
        attempted = true
        lock.unlock()
        let app = Self.xcodeAppURL()
        let loaded = app.flatMap { Bundle(path: $0.path)?.image(forResource: "swift-package") }
        lock.lock()
        cached = loaded
        lock.unlock()
    }

    var image: NSImage? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    private static func xcodeAppURL() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return fallbackAppURL() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let output, !output.isEmpty else { return fallbackAppURL() }
        let developer = URL(fileURLWithPath: output).standardizedFileURL
        return developer.deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func fallbackAppURL() -> URL? {
        let url = URL(fileURLWithPath: "/Applications/Xcode.app")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
