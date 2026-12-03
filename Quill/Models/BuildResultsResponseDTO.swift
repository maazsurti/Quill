import Foundation

struct BuildResultsResponseDTO: Decodable {
    struct Issue: Decodable {
        let issueType: String?
        let message: String
        let targetName: String?
        let sourceURL: String?
    }

    let status: String?
    let errors: [Issue]?
    let warnings: [Issue]?
    let analyzerWarnings: [Issue]?
}