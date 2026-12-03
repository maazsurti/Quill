import Foundation
import Testing

struct GitServiceTests {
    private let service = GitService()

    @Test func reportsStatusForModifiedAndUntrackedFiles() async throws {
        let repo = try makeRepo()
        try write("struct A { let one = 1 }\n", to: repo.appendingPathComponent("A.swift"))
        try write("struct A { let one = 2 }\n", to: repo.appendingPathComponent("A.swift"))
        try write("struct New {}\n", to: repo.appendingPathComponent("New.swift"))

        let changes = try await service.status(repo: repo)

        #expect(changes.contains { $0.path == "A.swift" && $0.status == .modified })
        #expect(changes.contains { $0.path == "New.swift" && $0.status == .untracked })
    }

    @Test func reportsDeletedFileInStatus() async throws {
        let repo = try makeRepo()
        try FileManager.default.removeItem(at: repo.appendingPathComponent("A.swift"))

        let changes = try await service.status(repo: repo)

        #expect(changes.contains { $0.path == "A.swift" && $0.status == .deleted })
    }

    @Test func logsCommitsNewestFirstWithSubjects() async throws {
        let repo = try makeRepo()
        try write("let second = 2\n", to: repo.appendingPathComponent("A.swift"))
        try commit(repo, message: "Second change")

        let commits = try await service.log(repo: repo)

        #expect(commits.count == 2)
        #expect(commits[0].subject == "Second change")
        #expect(commits[1].subject == "Initial commit")
        #expect(commits[0].shortHash.count >= 7)
        #expect(commits[0].id.hasPrefix(commits[0].shortHash))
        #expect(commits[0].author == "Quill Tests")
        #expect(commits[0].date.timeIntervalSince1970 > 1_600_000_000)
    }

    @Test func logIsEmptyForRepositoryWithoutCommits() async throws {
        let repo = try makeEmptyRepo()

        let commits = try await service.log(repo: repo)

        #expect(commits.isEmpty)
    }

    @Test func workingTreeDiffCoversTrackedEditsAndUntrackedFiles() async throws {
        let repo = try makeRepo()
        try write("struct A { let one = 2 }\n", to: repo.appendingPathComponent("A.swift"))
        try write("struct Fresh {}\n", to: repo.appendingPathComponent("Fresh.swift"))

        let diffs = try await service.workingTreeDiff(repo: repo)

        let modified = try #require(diffs.first { $0.newPath == "A.swift" })
        #expect(modified.hunks.count == 1)
        #expect(modified.hunks[0].lines.contains { $0.kind == .deletion && $0.text.contains("one = 1") })
        #expect(modified.hunks[0].lines.contains { $0.kind == .addition && $0.text.contains("one = 2") })

        let untracked = try #require(diffs.first { $0.newPath == "Fresh.swift" })
        #expect(untracked.oldPath == nil)
        #expect(untracked.hunks[0].lines.allSatisfy { $0.kind == .addition })
        #expect(untracked.hunks[0].lines.first?.text == "struct Fresh {}")
    }

    @Test func workingTreeDiffScopesToAPath() async throws {
        let repo = try makeRepo()
        try write("struct A { let one = 2 }\n", to: repo.appendingPathComponent("A.swift"))
        try write("struct B { let two = 2 }\n", to: repo.appendingPathComponent("B.swift"))

        let diffs = try await service.workingTreeDiff(repo: repo, path: "A.swift")

        #expect(diffs.count == 1)
        #expect(diffs[0].newPath == "A.swift")
    }

    @Test func commitDiffReportsChangesOfThatCommitOnly() async throws {
        let repo = try makeRepo()
        try write("struct A { let one = 2 }\n", to: repo.appendingPathComponent("A.swift"))
        try commit(repo, message: "Second change")
        try write("struct A { let one = 3 }\n", to: repo.appendingPathComponent("A.swift"))

        let commits = try await service.log(repo: repo)
        let head = try #require(commits.first)
        let diffs = try await service.commitDiff(repo: repo, commit: head.id)

        #expect(diffs.count == 1)
        let diff = try #require(diffs.first)
        #expect(diff.newPath == "A.swift")
        #expect(diff.hunks.flatMap(\.lines).contains { $0.kind == .addition && $0.text.contains("one = 2") })
        #expect(diff.hunks.flatMap(\.lines).contains { $0.kind == .addition && $0.text.contains("one = 3") } == false)
    }

    @Test func commitDiffShowsAddedFileAsWholeFile() async throws {
        let repo = try makeRepo()
        try write("struct Added {}\nlet end = true\n", to: repo.appendingPathComponent("Added.swift"))
        try commit(repo, message: "Add file")

        let commits = try await service.log(repo: repo)
        let head = try #require(commits.first)
        let diffs = try await service.commitDiff(repo: repo, commit: head.id)

        let diff = try #require(diffs.first { $0.newPath == "Added.swift" })
        #expect(diff.oldPath == nil)
        #expect(diff.hunks[0].lines.map(\.text).filter { !$0.isEmpty } == ["struct Added {}", "let end = true"])
    }

    @Test func findsRepositoryRootFromNestedDirectory() async throws {
        let repo = try makeRepo()
        let nested = repo.appendingPathComponent("Sources/Deep", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let root = await service.repositoryRoot(containing: nested)

        #expect(root?.path == repo.path)
    }

    @Test func reportsCommandFailureOutsideARepository() async throws {
        let directory = try Fixtures.tempDirectory()
        let file = directory.appendingPathComponent("A.swift")
        try write("struct A {}\n", to: file)

        await #expect(throws: GitService.GitError.self) {
            _ = try await service.status(repo: directory)
        }
    }

    private func makeRepo() throws -> URL {
        let repo = try makeEmptyRepo()
        try write("struct A { let one = 1 }\n", to: repo.appendingPathComponent("A.swift"))
        try write("struct B { let two = 1 }\n", to: repo.appendingPathComponent("B.swift"))
        try git(repo, ["add", "-A"])
        try git(repo, ["-c", "user.name=Quill Tests", "-c", "user.email=quill@example.com", "commit", "-m", "Initial commit"])
        return repo
    }

    private func makeEmptyRepo() throws -> URL {
        let repo = try Fixtures.tempDirectory()
        try git(repo, ["init", "-q", "-b", "main"])
        try git(repo, ["config", "user.name", "Quill Tests"])
        try git(repo, ["config", "user.email", "quill@example.com"])
        return repo
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    private func commit(_ repo: URL, message: String) throws {
        try git(repo, ["add", "-A"])
        try git(repo, ["commit", "-q", "-m", message])
    }

    private func git(_ repo: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", repo.path] + arguments
        let errorPipe = Pipe()
        let outPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = outPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let message = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw GitFixtureError.failed(arguments.joined(separator: " "), message)
        }
    }
}

enum GitFixtureError: Error {
    case failed(String, String)
}
