import Foundation

struct CompileCommand: Codable, Sendable {
    let file: String
    let directory: String
    let arguments: [String]
}
