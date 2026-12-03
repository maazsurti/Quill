import Foundation

extension BuildResultsResponseDTO {
    func convertToPlain() -> [Diagnostic] {
        let errors = (errors ?? []).map { $0.convertToPlain(severity: .error) }
        let warnings = (warnings ?? []).map { $0.convertToPlain(severity: .warning) }
        let analyzerWarnings = (analyzerWarnings ?? []).map { $0.convertToPlain(severity: .warning) }
        return errors + warnings + analyzerWarnings
    }
}

extension BuildResultsResponseDTO.Issue {
    func convertToPlain(severity: Diagnostic.Severity) -> Diagnostic {
        let location = sourceURL.flatMap(Self.parseLocation)
        return Diagnostic(
            fileURL: location?.file,
            line: location?.line,
            column: location?.column,
            severity: severity,
            message: message,
            target: targetName
        )
    }

    private static func parseLocation(_ raw: String) -> (file: URL, line: Int?, column: Int?)? {
        guard let components = URLComponents(string: raw), components.scheme == Constants.fileScheme else {
            return nil
        }
        let path = components.percentEncodedPath.removingPercentEncoding ?? components.path
        guard path.isEmpty == false else {
            return nil
        }

        var values: [String: Int] = [:]
        for pair in (components.fragment ?? "").split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, let value = Int(parts[1]) {
                values[String(parts[0])] = value
            }
        }
        return (
            URL(fileURLWithPath: path),
            values[Constants.startingLine].map { $0 + 1 },
            values[Constants.startingColumn].map { $0 + 1 }
        )
    }
}

private enum Constants {
    static let fileScheme = "file"
    static let startingLine = "StartingLineNumber"
    static let startingColumn = "StartingColumnNumber"
}