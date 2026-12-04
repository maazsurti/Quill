import Darwin
import Foundation
import SwiftTerm
import Testing

@MainActor
struct TerminalSessionTests {
    @Test func shellStartsOnlyWhenTheTerminalTabIsSelected() async throws {
        let project = try makeProject()
        let controller = WorkspaceController(projectURL: project)
        await controller.load()

        #expect(controller.terminalSession.shellProcessID == 0)
        #expect(controller.terminalSession.isRunning == false)

        controller.bottomTab = .terminal
        let started = try await waitUntil { controller.terminalSession.shellProcessID > 0 }

        #expect(started)
        #expect(controller.terminalSession.isRunning)
        controller.terminateTerminal()
    }

    @Test func selectingTheTerminalTwiceSpawnsOneShell() async throws {
        let project = try makeProject()
        let controller = WorkspaceController(projectURL: project)
        await controller.load()
        let session = controller.terminalSession
        session.start(in: project)

        #expect(try await waitUntil { session.shellProcessID > 0 })
        let pid = session.shellProcessID
        session.start(in: project)
        session.start(in: project)
        try await Task.sleep(for: .milliseconds(200))

        #expect(session.shellProcessID == pid)
        #expect(pidIsAlive(pid))
        session.terminate()
    }

    @Test func reportsExitAndRestartsWithANewProcess() async throws {
        let project = try makeProject()
        let session = TerminalSession()
        session.start(in: project)

        #expect(try await waitUntil { session.shellProcessID > 0 })
        let pid = session.shellProcessID
        send("exit 0\n", to: session)

        #expect(try await waitUntil { session.hasExited })
        #expect(session.isRunning == false)
        #expect(session.exitCode == 0)
        #expect(session.shellProcessID == 0)

        session.restart()
        #expect(try await waitUntil { session.shellProcessID > 0 })

        #expect(session.shellProcessID != pid)
        #expect(session.hasExited == false)
        session.terminate()
    }

    @Test func terminateLeavesNoDescendantProcesses() async throws {
        let project = try makeProject()
        let session = TerminalSession()
        session.start(in: project)

        #expect(try await waitUntil { session.shellProcessID > 0 })
        let pid = session.shellProcessID
        let marker = try Fixtures.tempDirectory().appendingPathComponent("sleep.pid")
        #expect(try await waitUntil(timeout: .seconds(5)) {
            let screen = String(data: session.view.getTerminal().getBufferAsData(), encoding: .utf8)
            return screen?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        })
        let command = "sh -c 'echo $$ > \(marker.path); exec sleep 120'\n"
        send(command, to: session)
        var appeared = try await waitUntil(timeout: .seconds(5)) {
            FileManager.default.fileExists(atPath: marker.path)
        }
        if !appeared {
            send(command, to: session)
            appeared = try await waitUntil(timeout: .seconds(5)) {
                FileManager.default.fileExists(atPath: marker.path)
            }
        }
        let children = (try? String(contentsOf: marker, encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .map { [$0] } ?? []
        #expect(appeared)
        #expect(children.isEmpty == false)
        let descendants = descendantPIDs(of: pid)
        #expect(children.allSatisfy { descendants.contains($0) })

        session.terminate()
        let settled = try await waitUntil(timeout: .seconds(6)) {
            pidIsAlive(pid) == false && children.allSatisfy { pidIsAlive($0) == false }
        }

        #expect(settled)
        #expect(descendantPIDs(of: pid).isEmpty)
        for child in children {
            #expect(pidIsAlive(child) == false)
        }
    }

    private func makeProject() throws -> URL {
        let root = try Fixtures.tempDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sample.xcodeproj", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("struct Sample {}\n".utf8).write(to: root.appendingPathComponent("Sample.swift"))
        return root
    }

    private func send(_ text: String, to session: TerminalSession) {
        session.view.process.send(data: ArraySlice(Array(text.utf8)))
    }

    private func waitUntil(
        timeout: Duration = .seconds(10),
        _ condition: () -> Bool
    ) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func descendantPIDs(of pid: pid_t) -> [pid_t] {
        var childrenByParent: [pid_t: [pid_t]] = [:]
        for (child, parent) in processTable() {
            childrenByParent[parent, default: []].append(child)
        }
        var result: [pid_t] = []
        var queue = childrenByParent[pid] ?? []
        while let next = queue.popLast() {
            result.append(next)
            queue.append(contentsOf: childrenByParent[next] ?? [])
        }
        return result
    }

    private func processTable() -> [(pid_t, pid_t)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Ao", "pid,ppid"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try? process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.split(separator: "\n").dropFirst().compactMap { line in
            let parts = line.split(separator: " ").compactMap { pid_t($0) }
            guard parts.count == 2 else { return nil }
            return (parts[0], parts[1])
        }
    }

    private func pidIsAlive(_ pid: pid_t) -> Bool {
        pid > 0 && kill(pid, 0) == 0
    }
}
