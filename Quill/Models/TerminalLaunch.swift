import Foundation

public struct TerminalLaunch: Sendable {
    public let executable: String
    public let arguments: [String]
    public let environment: [String]
    public let workingDirectory: String

    public init(
        workingDirectory: URL,
        environment source: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let shell = source["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        executable = shell
        arguments = ["-l"]
        var values = source
        values["TERM"] = "xterm-256color"
        environment = values.map { "\($0.key)=\($0.value)" }.sorted()
        self.workingDirectory = workingDirectory.standardizedFileURL.path
    }
}
