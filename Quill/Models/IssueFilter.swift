import Foundation

struct IssueFilter: Equatable {
    var text = ""
    var showsErrors = false
    var showsWarnings = false
    var recentOnly = false

    private static let recentWindow: TimeInterval = 600

    func matches(_ diagnostic: Diagnostic) -> Bool {
        allows(diagnostic) && matchesText(diagnostic)
    }

    func allowsTime(_ diagnostic: Diagnostic) -> Bool {
        !recentOnly || diagnostic.createdAt >= Date().addingTimeInterval(-Self.recentWindow)
    }

    func allows(_ diagnostic: Diagnostic) -> Bool {
        guard allowsTime(diagnostic) else { return false }
        guard showsErrors || showsWarnings else { return true }
        switch diagnostic.severity {
        case .error: return showsErrors
        case .warning: return showsWarnings
        case .note: return false
        }
    }

    func matchesText(_ diagnostic: Diagnostic) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return diagnostic.message.localizedCaseInsensitiveContains(query)
            || (diagnostic.fileURL?.lastPathComponent.localizedCaseInsensitiveContains(query) ?? false)
    }
}
