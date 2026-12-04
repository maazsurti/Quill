import Foundation

struct IssueFilter: Equatable {
    var text = ""
    var showsErrors = false
    var showsWarnings = false

    func matches(_ diagnostic: Diagnostic) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let matchesText = diagnostic.message.localizedCaseInsensitiveContains(query)
                || (diagnostic.fileURL?.lastPathComponent.localizedCaseInsensitiveContains(query) ?? false)
            guard matchesText else { return false }
        }
        guard showsErrors || showsWarnings else { return true }
        switch diagnostic.severity {
        case .error: return showsErrors
        case .warning: return showsWarnings
        case .note: return false
        }
    }
}
