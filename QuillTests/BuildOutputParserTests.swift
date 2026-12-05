import Foundation
import Testing

struct BuildOutputParserTests {
    private func issues(_ lines: [String]) -> [Diagnostic] {
        let parser = BuildOutputParser()
        for line in lines {
            parser.consume(line)
        }
        return parser.issues
    }

    @Test func parsesLocatedErrorWithLineAndColumn() {
        let parsed = issues(["/Users/me/App/Sources/ContentView.swift:12:5: error: cannot find 'Foo' in scope"])

        #expect(parsed.count == 1)
        #expect(parsed.first?.fileURL?.path == "/Users/me/App/Sources/ContentView.swift")
        #expect(parsed.first?.line == 12)
        #expect(parsed.first?.column == 5)
        #expect(parsed.first?.severity == .error)
        #expect(parsed.first?.message == "cannot find 'Foo' in scope")
    }

    @Test func parsesLocatedErrorWithoutAColumn() {
        let parsed = issues(["/tmp/A.swift:41: error: expected ')'"])

        #expect(parsed.first?.line == 41)
        #expect(parsed.first?.column == nil)
        #expect(parsed.first?.message == "expected ')'")
    }

    @Test func parsesWarningSeverity() {
        let parsed = issues(["/tmp/A.swift:3:1: warning: unused variable 'x'"])

        #expect(parsed.first?.severity == .warning)
    }

    @Test func keepsColonsInsideTheMessage() {
        let parsed = issues(["/tmp/A.swift:7:3: error: dictionary literal contains duplicate key: 'name'"])

        #expect(parsed.first?.message == "dictionary literal contains duplicate key: 'name'")
    }

    @Test func parsesFileOnlyAndToolDiagnostics() {
        let fileOnly = issues(["/tmp/A.m: error: use of undeclared identifier 'x'"])
        let tool = issues(["error: unable to attach DB"])

        #expect(fileOnly.first?.fileURL?.path == "/tmp/A.m")
        #expect(fileOnly.first?.line == nil)
        #expect(fileOnly.first?.message == "use of undeclared identifier 'x'")
        #expect(tool.first?.fileURL == nil)
        #expect(tool.first?.severity == .error)
        #expect(tool.first?.message == "unable to attach DB")
    }

    @Test func rejectsFalseLocations() {
        let parsed = issues(["warning: something: 12: foo"])

        #expect(parsed.first?.fileURL == nil)
        #expect(parsed.first?.line == nil)
        #expect(parsed.first?.message == "something: 12: foo")
    }

    @Test func rejectsUnrelatedBuildOutput() {
        #expect(issues(["Building scheme QuillApp"]).isEmpty)
        #expect(issues([""]).isEmpty)
        #expect(issues(["   "]).isEmpty)
        #expect(issues(["note:"]).isEmpty)
        #expect(issues(["note: Using new build system"]).isEmpty)
    }

    @Test func trimsSurroundingWhitespaceOnTheLine() {
        let parsed = issues(["\t /tmp/A.swift:1:1: warning:   spacing  "])

        #expect(parsed.first?.line == 1)
        #expect(parsed.first?.column == 1)
        #expect(parsed.first?.message.hasPrefix("spacing") == true)
    }

    @Test func resolvesRelativePathsAgainstTheWorkingDirectory() {
        let parsed = issues(["Sources/A.swift:4:1: error: boom"])

        #expect(parsed.first?.fileURL?.path.hasSuffix("Sources/A.swift") == true)
        #expect(parsed.first?.fileURL?.path.hasPrefix("/") == true)
    }

    @Test func capturesTheFollowingExcerpt() {
        let parsed = issues([
            "/tmp/A.swift:10:12: error: cannot find 'Foo' in scope",
            "  8 |   func f() {",
            "  9 |     let x = 1",
            " 10 |     return Foo",
            "    |            ^",
            "",
        ])

        #expect(parsed.first?.excerpt == [
            "  8 |   func f() {",
            "  9 |     let x = 1",
            " 10 |     return Foo",
            "    |            ^",
        ])
    }

    @Test func attachesNoteLinesToTheEnclosingIssue() {
        let parsed = issues([
            "/tmp/A.swift:9:2: error: cannot find 'Foo' in scope",
            "/tmp/A.swift:9:2: note: expanded from macro 'body'",
            "    return Foo",
        ])

        #expect(parsed.count == 2)
        #expect(parsed.first?.severity == .error)
        #expect(parsed.last?.severity == .note)
        #expect(parsed.last?.parentID == parsed.first?.id)
        #expect(parsed.last?.message == "expanded from macro 'body'")
        #expect(parsed.last?.line == 9)
        #expect(parsed.first?.excerpt == ["    return Foo"])
    }

    @Test func dropsNotesWithoutAPrecedingIssue() {
        let parsed = issues([
            "note: Using new build system",
            "/tmp/A.swift:2:1: error: boom",
            "note: standalone fix",
        ])

        #expect(parsed.count == 2)
        #expect(parsed.last?.message == "standalone fix")
        #expect(parsed.last?.parentID == parsed.first?.id)
    }

    @Test func attachesNotesAfterABlankLine() {
        let parsed = issues([
            "/tmp/A.swift:1:1: error: type 'A' does not conform to protocol 'Equatable'",
            "",
            "Swift.==:1:24: note: candidate would match if 'A' conformed to 'RawRepresentable'",
        ])

        #expect(parsed.count == 2)
        #expect(parsed.last?.parentID == parsed.first?.id)
    }

    @Test func capturesAtMostTwentyExcerptLines() {
        let lines = ["/tmp/A.swift:1:1: warning: unused variable 'x'"]
            + (0..<30).map { "    line \($0)" }
        let parsed = issues(lines)

        #expect(parsed.first?.excerpt.count == 20)
    }

    @Test func deduplicatesRepeatedIssuesAndTheirExcerpts() {
        let parsed = issues([
            "/tmp/A.swift:10:12: error: cannot find 'Foo' in scope",
            "    return Foo",
            "/tmp/A.swift:10:12: error: cannot find 'Foo' in scope",
            "    return Foo",
            "",
            "/tmp/A.swift:20:1: warning: unused variable 'y'",
        ])

        #expect(parsed.count == 2)
        #expect(parsed.first?.excerpt == ["    return Foo"])
        #expect(parsed.last?.message == "unused variable 'y'")
    }

    @Test func stripsTheTargetSuffix() {
        let parsed = issues([
            "/tmp/A.swift:10:12: error: cannot find 'Foo' in scope (in target 'App' from project 'App')"
        ])

        #expect(parsed.first?.message == "cannot find 'Foo' in scope")
        #expect(parsed.first?.target == "App")
    }

    @Test func takesTheTargetFromTheCurrentTask() {
        let parsed = issues([
            "SwiftCompile normal arm64 /tmp/A.swift (in target 'Feature' from project 'App')",
            "    cd /tmp",
            "/tmp/A.swift:4:1: error: boom",
        ])

        #expect(parsed.first?.target == "Feature")
    }

    @Test func parsesLinkerErrors() {
        let parsed = issues(["ld: framework not found Foo"])

        #expect(parsed.first?.severity == .error)
        #expect(parsed.first?.message == "ld: framework not found Foo")
    }
}

struct DiagnosticModelTests {
    @Test func controllerDropsFilelessNotes() {
        let filelessNote = Diagnostic(fileURL: nil, line: nil, column: nil, severity: .note, message: "Using new build system")
        let locatedNote = Diagnostic(
            fileURL: URL(fileURLWithPath: "/tmp/A.swift"),
            line: 3,
            column: 1,
            severity: .note,
            message: "expanded from macro"
        )
        let filelessWarning = Diagnostic(fileURL: nil, line: nil, column: nil, severity: .warning, message: "unused")

        #expect(filelessNote.isReportable == false)
        #expect(locatedNote.isReportable == true)
        #expect(filelessWarning.isReportable == true)
    }
}