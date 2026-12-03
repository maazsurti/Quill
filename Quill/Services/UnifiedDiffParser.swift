import Foundation

public enum UnifiedDiffParser {
    private struct IDCursor {
        var nextLine = 0
        var nextHunk = 0
    }

    public static func parse(_ text: String) -> [FileDiff] {
        var diffs: [FileDiff] = []
        var builder: Builder?
        var cursor = IDCursor()

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("diff --git ") {
                if let finished = builder?.build() {
                    diffs.append(finished)
                    cursor = builder?.cursor ?? cursor
                }
                builder = Builder(gitHeader: line, cursor: cursor)
                continue
            }
            guard builder != nil else { continue }
            builder?.consume(line)
        }

        if let finished = builder?.build() { diffs.append(finished) }
        return diffs
    }

    private struct Builder {
        private var oldPath: String?
        private var newPath: String?
        private var renameFrom: String?
        private var renameTo: String?
        private var isBinary = false
        private var hunks: [DiffHunk] = []
        private var currentHeader: String?
        private var currentLines: [DiffLine] = []
        private var oldCursor = 0
        private var newCursor = 0
        private(set) var cursor: IDCursor
        private var inHunk = false

        init(gitHeader: String, cursor: IDCursor) {
            self.cursor = cursor
            let parts = gitHeader.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count >= 4 {
                oldPath = Builder.cleanPath(String(parts[2]))
                newPath = Builder.cleanPath(String(parts[3]))
            }
        }

        static func cleanPath(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "/dev/null" else { return nil }
            if trimmed.hasPrefix("a/") || trimmed.hasPrefix("b/") {
                return String(trimmed.dropFirst(2))
            }
            return trimmed
        }

        static func headerPath(_ raw: String) -> String? {
            var value = raw
            if let tab = value.firstIndex(of: "\t") {
                value = String(value[value.startIndex..<tab])
            }
            value = value.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value != "/dev/null" else { return nil }
            if value.hasPrefix("a/") || value.hasPrefix("b/") {
                return String(value.dropFirst(2))
            }
            return value
        }

        mutating func consume(_ line: String) {
            if line.hasPrefix("@@") {
                flushHunk()
                beginHunk(line)
                return
            }

            if inHunk {
                if line.hasPrefix("\\ No newline at end of file") {
                    return
                }
                if line.hasPrefix("+") {
                    currentLines.append(
                        DiffLine(
                            id: cursor.nextLine,
                            kind: .addition,
                            oldNumber: nil,
                            newNumber: newCursor,
                            text: String(line.dropFirst())
                        )
                    )
                    cursor.nextLine += 1
                    newCursor += 1
                    return
                }
                if line.hasPrefix("-") {
                    currentLines.append(
                        DiffLine(
                            id: cursor.nextLine,
                            kind: .deletion,
                            oldNumber: oldCursor,
                            newNumber: nil,
                            text: String(line.dropFirst())
                        )
                    )
                    cursor.nextLine += 1
                    oldCursor += 1
                    return
                }
                if line.hasPrefix(" ") || line.isEmpty {
                    let text = line.isEmpty ? "" : String(line.dropFirst())
                    currentLines.append(
                        DiffLine(
                            id: cursor.nextLine,
                            kind: .context,
                            oldNumber: oldCursor,
                            newNumber: newCursor,
                            text: text
                        )
                    )
                    cursor.nextLine += 1
                    oldCursor += 1
                    newCursor += 1
                    return
                }
                if line.hasPrefix("diff --git ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
                    flushHunk()
                    inHunk = false
                } else {
                    return
                }
            }

            if line.hasPrefix("index ") || line.hasPrefix("new file mode")
                || line.hasPrefix("deleted file mode") || line.hasPrefix("old mode")
                || line.hasPrefix("new mode") || line.hasPrefix("similarity index")
                || line.hasPrefix("dissimilarity index") {
                return
            }
            if line.hasPrefix("--- ") {
                oldPath = Builder.headerPath(String(line.dropFirst(4)))
                return
            }
            if line.hasPrefix("+++ ") {
                newPath = Builder.headerPath(String(line.dropFirst(4)))
                return
            }
            if line.hasPrefix("rename from ") {
                renameFrom = Builder.cleanPath(String(line.dropFirst("rename from ".count)))
                return
            }
            if line.hasPrefix("rename to ") {
                renameTo = Builder.cleanPath(String(line.dropFirst("rename to ".count)))
                return
            }
            if line.hasPrefix("copy from ") {
                renameFrom = Builder.cleanPath(String(line.dropFirst("copy from ".count)))
                return
            }
            if line.hasPrefix("copy to ") {
                renameTo = Builder.cleanPath(String(line.dropFirst("copy to ".count)))
                return
            }
            if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                isBinary = true
            }
        }

        private mutating func beginHunk(_ header: String) {
            inHunk = true
            currentHeader = header
            currentLines = []
            let parts = header.split(separator: " ")
            oldCursor = 0
            newCursor = 0
            for part in parts {
                if part.hasPrefix("-") {
                    oldCursor = Builder.start(from: part, prefix: "-")
                } else if part.hasPrefix("+") {
                    newCursor = Builder.start(from: part, prefix: "+")
                }
            }
        }

        private static func start(from token: Substring, prefix: Character) -> Int {
            let body = token.dropFirst()
            let number = body.split(separator: ",").first.map(String.init) ?? "0"
            return Int(number) ?? 0
        }

        private mutating func flushHunk() {
            guard let header = currentHeader else { return }
            hunks.append(DiffHunk(id: cursor.nextHunk, header: header, lines: currentLines))
            cursor.nextHunk += 1
            currentHeader = nil
            currentLines = []
        }

        mutating func build() -> FileDiff? {
            flushHunk()
            let old = renameFrom ?? oldPath
            let new = renameTo ?? newPath
            guard old != nil || new != nil else { return nil }
            return FileDiff(oldPath: old, newPath: new, isBinary: isBinary, hunks: hunks)
        }
    }
}
