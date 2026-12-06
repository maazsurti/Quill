import Foundation

public struct GitService: Sendable {
    public enum GitError: Error, LocalizedError, Sendable {
        case commandFailed(String)

        public var errorDescription: String? {
            switch self {
            case let .commandFailed(detail):
                detail
            }
        }
    }

    public init() {}

    private static let executable = URL(fileURLWithPath: "/usr/bin/git")

    public func repositoryRoot(containing url: URL) async -> URL? {
        let start = url.standardizedFileURL
        let directory = (try? start.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            ? start
            : start.deletingLastPathComponent()

        guard let output = try? await output(
            ["-C", directory.path, "--no-pager", "rev-parse", "--show-toplevel"],
            allowOne: false
        ) else { return nil }

        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    public func status(repo: URL) async throws -> [GitFileChange] {
        let output = try await output(
            base(repo) + ["status", "--porcelain=v1", "-z", "--untracked-files=all"],
            allowOne: false
        )
        return Self.parseStatus(output)
    }

    public func log(repo: URL, limit: Int = 300, path: String? = nil) async throws -> [GitCommit] {
        guard await hasHead(repo: repo) else { return [] }

        var arguments = base(repo) + [
            "log",
            "--no-color",
            "-n", String(limit),
            "--format=%H%x1f%h%x1f%an%x1f%aI%x1f%P%x1f%D%x1f%s%x1e",
        ]
        if let path {
            arguments.append(contentsOf: ["--", path])
        }

        let remotes = await remoteNames(repo: repo)
        let output = try await output(arguments, allowOne: false)
        return Self.parseLog(output, remotes: remotes)
    }

    private func remoteNames(repo: URL) async -> Set<String> {
        let text = (try? await output(base(repo) + ["remote"], allowOne: true)) ?? ""
        let names = text.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return Set(names.filter { !$0.isEmpty })
    }

    public func workingTreeDiff(repo: URL, path: String? = nil) async throws -> [FileDiff] {
        var diffs: [FileDiff] = []
        if await hasHead(repo: repo) {
            var arguments = base(repo) + ["diff", "--no-color", "--no-ext-diff", "HEAD", "-U3"]
            if let path { arguments.append(contentsOf: ["--", path]) }
            diffs += UnifiedDiffParser.parse(try await output(arguments, allowOne: false))
        } else {
            var staged = base(repo) + ["diff", "--no-color", "--no-ext-diff", "--cached", "-U3"]
            var unstaged = base(repo) + ["diff", "--no-color", "--no-ext-diff", "-U3"]
            if let path {
                staged.append(contentsOf: ["--", path])
                unstaged.append(contentsOf: ["--", path])
            }
            diffs += UnifiedDiffParser.parse(try await output(staged, allowOne: false))
            diffs += UnifiedDiffParser.parse(try await output(unstaged, allowOne: false))
        }

        for change in try await status(repo: repo) where change.status == .untracked {
            if let path, !Self.matches(change.path, scope: path) { continue }
            let file = repo.appendingPathComponent(change.path)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue
            else { continue }

            let arguments = base(repo)
                + ["diff", "--no-color", "--no-ext-diff", "--no-index", "-U3", "--", "/dev/null", file.path]
            let parsed = try await output(arguments, allowOne: true)
            for diff in UnifiedDiffParser.parse(parsed) {
                diffs.append(
                    FileDiff(oldPath: nil, newPath: change.path, isBinary: diff.isBinary, hunks: diff.hunks)
                )
            }
        }

        return diffs
    }

    public func commit(repo: URL, message: String) async throws {
        _ = try await output(base(repo) + ["add", "-A"], allowOne: false)
        _ = try await output(base(repo) + ["commit", "-m", message], allowOne: false)
    }

    public func commitDiff(repo: URL, commit: String) async throws -> [FileDiff] {
        let arguments = base(repo)
            + ["show", "--no-color", "--no-ext-diff", "--format=", "-U3", "-M", commit]
        return UnifiedDiffParser.parse(try await output(arguments, allowOne: false))
    }

    private func hasHead(repo: URL) async -> Bool {
        let result = try? await output(
            base(repo) + ["rev-parse", "--verify", "HEAD"],
            allowOne: false
        )
        return result?.isEmpty == false
    }

    private func base(_ repo: URL) -> [String] {
        ["-C", repo.standardizedFileURL.path, "--no-pager"]
    }

    private func output(_ arguments: [String], allowOne: Bool) async throws -> String {
        let command = ProcessCommand(Self.executable.path, arguments)
        let service = ProcessService()
        if allowOne {
            let (stream, _) = service.stream(command)
            var lines: [String] = []
            var status = Int32(-1)
            for await event in stream {
                switch event {
                case .lines(let batch):
                    lines.append(contentsOf: batch)
                case .exit(let code):
                    status = code
                }
            }
            guard status == 0 || status == 1 else {
                throw GitError.commandFailed(Self.failureText(code: status, lines: lines))
            }
            return lines.joined(separator: "\n")
        }

        let result = await service.run(command)
        guard result.succeeded else {
            throw GitError.commandFailed(Self.failureText(code: result.status, lines: result.failureTail))
        }
        return result.output
    }

    private static func failureText(code: Int32, lines: [String]) -> String {
        let detail = lines.suffix(8).joined(separator: "\n")
        return detail.isEmpty
            ? "git exited with code \(code)."
            : "git exited with code \(code).\n\(detail)"
    }

    static func matches(_ path: String, scope: String) -> Bool {
        path == scope || path.hasPrefix(scope.hasSuffix("/") ? scope : scope + "/")
    }

    static func parseStatus(_ output: String) -> [GitFileChange] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: true)
        var changes: [GitFileChange] = []
        var index = 0

        while index < fields.count {
            let field = String(fields[index])
            index += 1
            guard field.count >= 4 else { continue }
            let codeChars = Array(field.prefix(2))
            let path = String(field.dropFirst(3))

            if codeChars.contains("R") || codeChars.contains("C") {
                let previous = index < fields.count ? String(fields[index]) : nil
                index += 1
                changes.append(GitFileChange(path: path, oldPath: previous, status: .renamed))
                continue
            }

            let status: GitFileChange.Status
            if codeChars.contains("U") || (codeChars[0] == "A" && codeChars[1] == "A")
                || (codeChars[0] == "D" && codeChars[1] == "D") {
                status = .conflicted
            } else if codeChars == ["?", "?"] {
                status = .untracked
            } else if codeChars.contains("A") {
                status = .added
            } else if codeChars.contains("D") {
                status = .deleted
            } else {
                status = .modified
            }
            changes.append(GitFileChange(path: path, oldPath: nil, status: status))
        }

        return changes
    }

    static func parseLog(_ output: String, remotes: Set<String> = []) -> [GitCommit] {
        let records = output.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        return records.compactMap { record -> GitCommit? in
            let text = record.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let parts = text.split(separator: "\u{1f}", omittingEmptySubsequences: false)
            guard parts.count >= 7 else { return nil }
            let dateText = String(parts[3])
            return GitCommit(
                id: String(parts[0]),
                shortHash: String(parts[1]),
                author: String(parts[2]),
                date: formatter.date(from: dateText) ?? Date(timeIntervalSince1970: 0),
                subject: parts[6...].joined(separator: "\u{1f}"),
                parents: parts[4].split(separator: " ").map(String.init),
                refs: Self.parseRefs(String(parts[5]), remotes: remotes)
            )
        }
    }

    static func parseRefs(_ text: String, remotes: Set<String>) -> [GitRef] {
        let order: [GitRef.Kind: Int] = [.head: 0, .tag: 1, .branch: 2, .remote: 3]
        let refs = text.split(separator: ",").compactMap { raw -> GitRef? in
            let entry = raw.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty, entry != "HEAD" else { return nil }
            if entry.hasPrefix("HEAD -> ") {
                return GitRef(name: String(entry.dropFirst("HEAD -> ".count)), kind: .head)
            }
            if entry.hasPrefix("tag: ") {
                return GitRef(name: String(entry.dropFirst("tag: ".count)), kind: .tag)
            }
            let segments = entry.split(separator: "/", maxSplits: 1)
            if segments.count == 2 {
                let candidate = String(segments[0])
                if String(segments[1]) == "HEAD" { return nil }
                if remotes.isEmpty || remotes.contains(candidate) {
                    return GitRef(name: entry, kind: .remote)
                }
            }
            return GitRef(name: entry, kind: .branch)
        }
        return refs.enumerated()
            .sorted { left, right in
                let l = order[left.element.kind] ?? 4
                let r = order[right.element.kind] ?? 4
                return l == r ? left.offset < right.offset : l < r
            }
            .map(\.element)
    }
}
