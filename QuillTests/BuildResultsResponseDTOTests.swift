import Foundation
import Testing

struct BuildResultsResponseDTOTests {
    private static let fixture = """
    {
      "actionTitle": "Build BrokenSample",
      "analyzerWarningCount": 0,
      "analyzerWarnings": [],
      "destination": {
        "architecture": "arm64",
        "deviceId": "43FA1C18-D0D3-4F12-9EBF-E86BE5639483",
        "deviceName": "iPhone 18 Pro",
        "modelName": "iPhone 18 Pro",
        "osBuildNumber": "24B8117",
        "osVersion": "27.2",
        "platform": "iOS Simulator"
      },
      "endTime": 1796287530.664,
      "errorCount": 1,
      "errors": [
        {
          "className": "DVTTextDocumentLocation",
          "issueType": "Swift Compiler Error",
          "message": "Cannot find 'missingSymbol' in scope",
          "sourceURL": "file:///tmp/quill-diag-sample/Sources/App.swift#EndingColumnNumber=11&EndingLineNumber=13&StartingColumnNumber=11&StartingLineNumber=13&Timestamp=817980325.918341"
        }
      ],
      "startTime": 1796287525.907,
      "status": "failed",
      "warningCount": 0,
      "warnings": []
    }
    """

    private static let warningFixture = """
    {
      "status": "succeeded",
      "errors": [],
      "warnings": [
        {
          "issueType": "Warning",
          "message": "Initialization of immutable value 'unusedValue' was never used",
          "targetName": "BrokenSample",
          "sourceURL": "file:///tmp/quill-diag-sample/Sources/App.swift#EndingColumnNumber=24&EndingLineNumber=16&StartingColumnNumber=8&StartingLineNumber=16"
        }
      ],
      "analyzerWarnings": []
    }
    """

    @Test func mapsErrorsWithOneBasedLocations() throws {
        let data = try #require(Self.fixture.data(using: .utf8))
        let response = try JSONDecoder().decode(BuildResultsResponseDTO.self, from: data)
        let issues = response.convertToPlain()

        #expect(issues.count == 1)
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.message == "Cannot find 'missingSymbol' in scope")
        #expect(issues.first?.fileURL?.path == "/tmp/quill-diag-sample/Sources/App.swift")
        #expect(issues.first?.line == 14)
        #expect(issues.first?.column == 12)
        #expect(issues.first?.excerpt.isEmpty == true)
    }

    @Test func mapsWarningsAndTargets() throws {
        let data = try #require(Self.warningFixture.data(using: .utf8))
        let response = try JSONDecoder().decode(BuildResultsResponseDTO.self, from: data)
        let issues = response.convertToPlain()

        #expect(issues.count == 1)
        #expect(issues.first?.severity == .warning)
        #expect(issues.first?.target == "BrokenSample")
        #expect(issues.first?.line == 17)
        #expect(issues.first?.column == 9)
    }
}