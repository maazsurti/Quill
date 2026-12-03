import Foundation
import Testing

struct DiagnosticParserTests {
    @Test func parsesLocatedErrorWithLineAndColumn() throws {
        let diagnostic = try #require(
            DiagnosticParser.parse("/Users/me/App/Sources/ContentView.swift:12:5: error: cannot find 'Foo' in scope")
        )

        #expect(diagnostic.fileURL?.path == "/Users/me/App/Sources/ContentView.swift")
        #expect(diagnostic.line == 12)
        #expect(diagnostic.column == 5)
        #expect(diagnostic.severity == .error)
        #expect(diagnostic.message == "cannot find 'Foo' in scope")
    }

    @Test func parsesWarningAndNoteSeverities() throws {
        let warning = try #require(DiagnosticParser.parse("/tmp/A.swift:3:1: warning: unused variable 'x'"))
        let note = try #require(DiagnosticParser.parse("/tmp/A.swift:9:2: note: expanded from macro 'body'"))

        #expect(warning.severity == .warning)
        #expect(note.severity == .note)
    }

    @Test func rejectsLocatedErrorWithoutAColumn() {
        #expect(DiagnosticParser.parse("/tmp/A.swift:41: error: expected ')'") == nil)
    }

    @Test func keepsColonsInsideTheMessage() throws {
        let diagnostic = try #require(
            DiagnosticParser.parse("/tmp/A.swift:7:3: error: dictionary literal contains duplicate key: 'name'")
        )

        #expect(diagnostic.message == "dictionary literal contains duplicate key: 'name'")
    }

    @Test func parsesBareSeverityLinesWithoutFile() throws {
        let error = try #require(DiagnosticParser.parse("error: unable to attach DB"))
        let note = try #require(DiagnosticParser.parse("note: Using new build system"))

        #expect(error.fileURL == nil)
        #expect(error.severity == .error)
        #expect(error.message == "unable to attach DB")
        #expect(note.fileURL == nil)
        #expect(note.severity == .note)
    }

    @Test func rejectsUnrelatedBuildOutput() {
        #expect(DiagnosticParser.parse("Building scheme QuillApp") == nil)
        #expect(DiagnosticParser.parse("") == nil)
        #expect(DiagnosticParser.parse("   ") == nil)
        #expect(DiagnosticParser.parse("note:") == nil)
    }

    @Test func trimsSurroundingWhitespaceOnTheLine() throws {
        let padded = try #require(DiagnosticParser.parse("\t /tmp/A.swift:1:1: warning:   spacing  "))
        let plain = try #require(DiagnosticParser.parse("  /tmp/A.swift:1:1: warning:   spacing  "))

        #expect(plain.line == 1)
        #expect(plain.column == 1)
        #expect(plain.message.hasPrefix("spacing"))
        #expect(padded.fileURL?.path == plain.fileURL?.path)
        #expect(padded.message == plain.message)
    }

    @Test func resolvesRelativePathsAgainstTheWorkingDirectory() throws {
        let diagnostic = try #require(DiagnosticParser.parse("Sources/A.swift:4:1: error: boom"))

        #expect(diagnostic.fileURL?.path.hasSuffix("Sources/A.swift") == true)
        #expect(diagnostic.fileURL?.path.hasPrefix("/") == true)
    }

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
