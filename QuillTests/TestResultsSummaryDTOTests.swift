import Foundation
import Testing

struct TestResultsSummaryDTOTests {
    private static func fixtureData() throws -> Data {
        let url = try #require(
            Bundle(for: ShortcutComboTests.self)
                .url(forResource: "TestResultsSummaryFixture", withExtension: "json")
        )
        return try Data(contentsOf: url)
    }

    private static let locatedFixture = """
    {
      "result": "Failed",
      "totalTestCount": 1,
      "failedTests": 1,
      "testFailures": [
        {
          "failureText": "XCTAssertEqual failed: (2) is not equal to (3)",
          "targetName": "CaptureTests",
          "testName": "testFails()",
          "sourceLocation": {
            "filePath": "/tmp/capture/Tests/CaptureTests.swift",
            "lineNumber": 10
          }
        }
      ]
    }
    """

    @Test func decodesCapturedSummary() throws {
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: Self.fixtureData())

        #expect(summary.result == "Failed")
        #expect(summary.totalTestCount == 2)
        #expect(summary.failedTests == 1)
        #expect(summary.testFailures?.count == 1)
        #expect(summary.testFailures?.first?.testName == "testFails()")
        #expect(summary.testFailures?.first?.targetName == "CaptureTests")
    }

    @Test func mapsCapturedFailureToMessageOnlyIssue() throws {
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: Self.fixtureData())
        let issues = summary.convertToPlain()

        #expect(issues.count == 1)
        let issue = try #require(issues.first)
        #expect(issue.severity == .error)
        #expect(issue.fileURL == nil)
        #expect(issue.line == nil)
        #expect(issue.target == "CaptureTests")
        let failureText = try #require(summary.testFailures?.first?.failureText)
        #expect(issue.message == "testFails(): \(failureText)")
        #expect(issue.message.contains("Two should not equal three"))
        #expect(issue.excerpt.isEmpty)
    }

    @Test func mapsProvidedLocation() throws {
        let data = try #require(Self.locatedFixture.data(using: .utf8))
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: data)
        let issue = try #require(summary.convertToPlain().first)

        #expect(issue.fileURL?.path == "/tmp/capture/Tests/CaptureTests.swift")
        #expect(issue.line == 10)
        #expect(issue.severity == .error)
    }

    @Test func skipsFailuresAlreadyReportedByTheBuildParser() throws {
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: Self.fixtureData())
        let live = [
            Diagnostic(
                fileURL: URL(fileURLWithPath: "/tmp/capture/Tests/CaptureTests.swift"),
                line: 10,
                severity: .error,
                message: "-[CaptureTests.CaptureTests testFails] : XCTAssertEqual failed"
            ),
        ]

        #expect(summary.convertToPlain(avoiding: live).isEmpty)
    }

    @Test func keepsFailuresTheBuildParserDidNotReport() throws {
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: Self.fixtureData())
        let live = [
            Diagnostic(severity: .warning, message: "testFails() unrelated warning"),
        ]

        #expect(summary.convertToPlain(avoiding: live).count == 1)
    }

    @Test func ignoresMissingFailures() throws {
        let data = try #require(#"{"result":"Passed","totalTestCount":2}"#.data(using: .utf8))
        let summary = try JSONDecoder().decode(TestResultsSummaryDTO.self, from: data)

        #expect(summary.convertToPlain().isEmpty)
    }
}
