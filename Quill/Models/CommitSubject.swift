import Foundation

struct CommitSubject: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case feat
        case fix
        case refactor
        case perf
        case docs
        case test
        case build
        case ci
        case chore
        case style
        case revert
    }

    let kind: Kind
    let scope: String?
    let isBreaking: Bool
    let rest: String

    static func parse(_ subject: String) -> CommitSubject? {
        guard let match = subject.wholeMatch(of: /(\w+)(?:\(([^)]+)\))?(!)?: (.+)/) else {
            return nil
        }
        guard let kind = Kind(rawValue: String(match.output.1)) else { return nil }
        return CommitSubject(
            kind: kind,
            scope: match.output.2.map(String.init),
            isBreaking: match.output.3 != nil,
            rest: String(match.output.4)
        )
    }
}
