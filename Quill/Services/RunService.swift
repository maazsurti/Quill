import Foundation

public struct RunService: Sendable {
    public enum RunError: Error, LocalizedError, Sendable {
        case simulatorCommand(String)

        public var errorDescription: String? {
            switch self {
            case let .simulatorCommand(detail):
                detail
            }
        }
    }

    public init() {}

    public func bootIfNeeded(udid: String) async throws {
        do {
            _ = try await ProcessRunner.run(["simctl", "boot", udid])
        } catch {
            let description = error.localizedDescription
            if description.localizedCaseInsensitiveContains("current state: Booted")
                || description.localizedCaseInsensitiveContains("Unable to boot device in current state: Booted") {
                return
            }
            throw error
        }
    }

    public func openDeviceHub() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", "com.apple.dt.Devices"]
        try process.run()
    }

    public func install(app: URL, udid: String) async throws {
        _ = try await ProcessRunner.run(["simctl", "install", udid, app.path])
    }

    public func launch(bundleID: String, udid: String) -> AsyncThrowingStream<String, Error> {
        ProcessRunner.stream([
            "simctl", "launch",
            "--console-pty",
            "--terminate-running-process",
            udid,
            bundleID,
        ])
    }

    public func logStream(udid: String, executableName: String) -> AsyncThrowingStream<String, Error> {
        ProcessRunner.stream([
            "simctl", "spawn", udid,
            "log", "stream",
            "--style", "compact",
            "--level", "debug",
            "--predicate", "process == \"\(executableName)\"",
        ])
    }

    public func terminate(bundleID: String, udid: String) async throws {
        do {
            _ = try await ProcessRunner.run(["simctl", "terminate", udid, bundleID])
        } catch {
            let description = error.localizedDescription
            if description.localizedCaseInsensitiveContains("found nothing to terminate")
                || description.localizedCaseInsensitiveContains("No such process") {
                return
            }
            throw error
        }
    }

    public func install(app: URL, deviceID: String) async throws {
        _ = try await ProcessRunner.run([
            "devicectl", "device", "install", "app",
            "--device", deviceID,
            app.path,
        ])
    }

    public func launch(bundleID: String, deviceID: String) -> AsyncThrowingStream<String, Error> {
        ProcessRunner.stream([
            "devicectl", "device", "process", "launch",
            "--console",
            "--terminate-existing",
            "--device", deviceID,
            bundleID,
        ])
    }
}
