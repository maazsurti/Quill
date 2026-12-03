import Foundation
import Testing

struct TerminalLaunchTests {
    @Test func usesTheUsersShellWithALoginFlag() {
        let launch = TerminalLaunch(
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            environment: ["SHELL": "/bin/zsh", "PATH": "/usr/bin:/bin"]
        )

        #expect(launch.executable == "/bin/zsh")
        #expect(launch.arguments == ["-l"])
    }

    @Test func fallsBackToZshWhenShellIsMissingOrEmpty() {
        let missing = TerminalLaunch(
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            environment: ["PATH": "/usr/bin:/bin"]
        )
        let empty = TerminalLaunch(
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            environment: ["SHELL": ""]
        )

        #expect(missing.executable == "/bin/zsh")
        #expect(empty.executable == "/bin/zsh")
    }

    @Test func forcesATerminalTypeAndKeepsTheRestOfTheEnvironment() {
        let launch = TerminalLaunch(
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            environment: ["SHELL": "/bin/zsh", "TERM": "dumb", "CUSTOM": "value"]
        )

        #expect(launch.environment.contains("TERM=xterm-256color"))
        #expect(launch.environment.contains("TERM=dumb") == false)
        #expect(launch.environment.contains("CUSTOM=value"))
        #expect(launch.environment == launch.environment.sorted())
    }

    @Test func standardisesTheWorkingDirectory() {
        let launch = TerminalLaunch(
            workingDirectory: URL(fileURLWithPath: "/tmp/quill-test/../quill-test", isDirectory: true),
            environment: ["SHELL": "/bin/zsh"]
        )

        #expect(launch.workingDirectory == "/tmp/quill-test")
    }
}
