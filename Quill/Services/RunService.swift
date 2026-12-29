import AppKit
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
            try await ProcessService().check(ProcessCommand("simctl", ["boot", udid]))
        } catch {
            let description = error.localizedDescription
            if description.localizedCaseInsensitiveContains("current state: Booted")
                || description.localizedCaseInsensitiveContains("Unable to boot device in current state: Booted") {
                return
            }
            throw error
        }
    }

    public func openDeviceHub() async {
        _ = await ProcessService().run(
            ProcessCommand("/usr/bin/open", ["-b", "com.apple.dt.Devices"])
        )
    }

    public func install(app: URL, udid: String) async throws {
        try await ProcessService().check(ProcessCommand("simctl", ["install", udid, app.path]))
    }

    func launch(
        bundleID: String,
        udid: String,
        arguments: [String] = [],
        environment: [String: String] = [:]
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        var commandArguments = [
            "launch",
            "--console-pty",
            "--terminate-running-process",
            udid,
            bundleID,
        ]
        commandArguments.append(contentsOf: arguments)
        let prefixedEnvironment = Dictionary(
            uniqueKeysWithValues: environment.map { ("SIMCTL_CHILD_" + $0.key, $0.value) }
        )
        return ProcessService().stream(
            ProcessCommand("simctl", commandArguments, environment: prefixedEnvironment)
        )
    }

    public func logStream(
        udid: String,
        executableName: String,
        appName: String
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        ProcessService().stream(
            ProcessCommand("simctl", [
                "spawn", udid,
                "log", "stream",
                "--style", "compact",
                "--level", "debug",
                "--predicate",
                "process == \"\(executableName)\" AND NOT subsystem BEGINSWITH \"com.apple.\" AND (subsystem LIKE \"*\" OR senderImagePath CONTAINS \"/\(appName)/\")",
            ])
        )
    }

    public func terminate(
        bundleID: String,
        udid: String,
        gracePeriod: TimeInterval = 2
    ) async {
        let (stream, handle) = ProcessService().stream(
            ProcessCommand("simctl", ["terminate", udid, bundleID])
        )
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(gracePeriod))
            guard Task.isCancelled == false else { return }
            handle.cancel(gracePeriod: gracePeriod)
        }
        for await _ in stream {
        }
        watchdog.cancel()
    }

    func launchMac(
        app: URL,
        executableName: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        workingDirectory: URL? = nil
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        let executable = app
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        return ProcessService().stream(
            ProcessCommand(
                executable.path,
                arguments,
                in: workingDirectory ?? app.deletingLastPathComponent(),
                environment: environment
            )
        )
    }

    @MainActor
    public static func activate(processIdentifier: Int32) async {
        for attempt in 0..<3 {
            if let app = NSRunningApplication(processIdentifier: processIdentifier) {
                app.activate()
                return
            }
            guard attempt < 2 else { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    public func install(app: URL, deviceID: String) async throws {
        try await ProcessService().check(
            ProcessCommand("devicectl", [
                "device", "install", "app",
                "--device", deviceID,
                app.path,
            ])
        )
    }

    func launch(
        bundleID: String,
        deviceID: String,
        arguments: [String] = [],
        environment: [String: String] = [:]
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        var commandArguments = [
            "device", "process", "launch",
            "--console",
            "--terminate-existing",
            "--device", deviceID,
            "--",
            bundleID,
        ]
        commandArguments.append(contentsOf: arguments)
        let prefixedEnvironment = Dictionary(
            uniqueKeysWithValues: environment.map { ("DEVICECTL_CHILD_" + $0.key, $0.value) }
        )
        return ProcessService().stream(
            ProcessCommand("devicectl", commandArguments, environment: prefixedEnvironment)
        )
    }
}
