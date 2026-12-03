import Darwin
import Foundation
import Testing

struct ProcessServiceTests {
    @Test func streamsEachLineAndFlushesAPartialLastLine() async {
        let (stream, _) = ProcessService().stream(
            ProcessCommand("/bin/sh", ["-c", "printf 'one\\ntwo\\n'; sleep 0.4; printf 'three'"])
        )

        var batches: [[String]] = []
        var status: Int32?
        for await event in stream {
            switch event {
            case .lines(let lines):
                batches.append(lines)
            case .exit(let code):
                status = code
            }
        }

        #expect(batches.first == ["one", "two"])
        #expect(batches.flatMap { $0 } == ["one", "two", "three"])
        #expect(status == 0)
    }

    @Test func cancelFallsBackToTerminateWhenInterruptIsIgnored() async throws {
        let (stream, handle) = ProcessService().stream(
            ProcessCommand("/bin/sh", ["-c", "trap '' INT; exec sleep 30"])
        )
        let collector = Task { () -> Int32 in
            var status = Int32(-1)
            for await event in stream {
                if case .exit(let code) = event {
                    status = code
                }
            }
            return status
        }

        try await Task.sleep(for: .milliseconds(300))
        #expect(handle.isRunning)

        let start = ContinuousClock.now
        handle.cancel(gracePeriod: 0.5)
        let status = await collector.value
        let elapsed = start.duration(to: ContinuousClock.now)

        #expect(status == SIGTERM)
        #expect(elapsed < .seconds(4))
        #expect(handle.isCancelled)
    }

    @Test func cancelFallsBackToKillWhenInterruptAndTerminateAreIgnored() async throws {
        let (stream, handle) = ProcessService().stream(
            ProcessCommand("/bin/sh", ["-c", "trap '' INT TERM; exec sleep 30"])
        )
        let collector = Task { () -> Int32 in
            var status = Int32(-1)
            for await event in stream {
                if case .exit(let code) = event {
                    status = code
                }
            }
            return status
        }

        try await Task.sleep(for: .milliseconds(300))
        #expect(handle.isRunning)

        let start = ContinuousClock.now
        handle.cancel(gracePeriod: 0.3)
        let status = await collector.value
        let elapsed = start.duration(to: ContinuousClock.now)

        #expect(status == SIGKILL)
        #expect(elapsed >= .milliseconds(500))
        #expect(elapsed < .seconds(4))
    }

    @Test func drainTimeoutEndsTheStreamWhenAGrandchildHoldsThePipe() async throws {
        let (stream, _) = ProcessService().stream(
            ProcessCommand("/bin/sh", ["-c", "sleep 30 & echo $!; exit 0"])
        )

        let start = ContinuousClock.now
        var lines: [String] = []
        var status: Int32?
        for await event in stream {
            switch event {
            case .lines(let batch):
                lines.append(contentsOf: batch)
            case .exit(let code):
                status = code
            }
        }
        let elapsed = start.duration(to: ContinuousClock.now)

        let grandchild = lines.compactMap { pid_t($0) }.last ?? 0
        if grandchild > 0 {
            kill(grandchild, SIGKILL)
        }

        #expect(status == 0)
        #expect(elapsed >= .milliseconds(1500))
        #expect(elapsed < .seconds(6))
    }
}
