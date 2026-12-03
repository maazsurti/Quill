import Foundation

struct TestResultsSummaryDTO: Decodable {
    struct Failure: Decodable {
        struct Location: Decodable {
            let filePath: String?
            let lineNumber: Int?
        }

        let testName: String?
        let targetName: String?
        let failureText: String
        let sourceLocation: Location?
    }

    let result: String?
    let totalTestCount: Int?
    let failedTests: Int?
    let testFailures: [Failure]?
}
