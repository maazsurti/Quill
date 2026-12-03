import Foundation
import Testing

struct IssueMergerTests {
    private let file = URL(fileURLWithPath: "/tmp/A.swift")

    @Test func prefersTheBundleAndGraftsLiveDetails() {
        let live = Diagnostic(
            fileURL: file,
            line: 10,
            column: 5,
            severity: .error,
            message: "Cannot find 'Foo' in scope",
            excerpt: [" 10 |     return Foo", "    |            ^"],
            target: "Feature"
        )
        let bundle = Diagnostic(
            fileURL: file,
            line: 10,
            severity: .error,
            message: "Cannot find 'Foo' in scope",
            target: "App"
        )

        let merged = IssueMerger.merge(live: [live], bundle: [bundle])

        #expect(merged.count == 1)
        #expect(merged.first?.excerpt == live.excerpt)
        #expect(merged.first?.column == 5)
        #expect(merged.first?.target == "App")
    }

    @Test func keepsLiveIssuesWhenTheBundleIsEmpty() {
        let live = Diagnostic(fileURL: file, line: 3, severity: .warning, message: "unused")

        let merged = IssueMerger.merge(live: [live], bundle: [])

        #expect(merged == [live])
    }

    @Test func keepsBundleIssuesTheLogMissed() {
        let live = Diagnostic(fileURL: file, line: 3, severity: .warning, message: "unused")
        let bundle = Diagnostic(
            fileURL: file,
            line: 12,
            severity: .error,
            message: "Cannot find 'Bar' in scope",
            target: "App"
        )

        let merged = IssueMerger.merge(live: [live], bundle: [bundle])

        #expect(merged.count == 1)
        #expect(merged.first?.message == "Cannot find 'Bar' in scope")
        #expect(merged.first?.excerpt.isEmpty == true)
    }
}