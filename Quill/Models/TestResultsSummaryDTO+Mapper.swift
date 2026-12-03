import Foundation

extension TestResultsSummaryDTO {
    func convertToPlain(avoiding existing: [Diagnostic] = []) -> [Diagnostic] {
        (testFailures ?? []).compactMap { failure in
            failure.isRepresented(in: existing) ? nil : failure.convertToPlain()
        }
    }
}

extension TestResultsSummaryDTO.Failure {
    func convertToPlain() -> Diagnostic {
        let location = sourceLocation.flatMap { location -> (file: URL, line: Int?)? in
            guard let path = location.filePath, path.isEmpty == false else {
                return nil
            }
            return (URL(fileURLWithPath: path), location.lineNumber)
        }
        return Diagnostic(
            fileURL: location?.file,
            line: location?.line,
            severity: .error,
            message: message,
            target: targetName
        )
    }

    func isRepresented(in existing: [Diagnostic]) -> Bool {
        guard let testName, testName.isEmpty == false else {
            return false
        }
        let base = testName.hasSuffix("()") ? String(testName.dropLast(2)) : testName
        return existing.contains { $0.severity == .error && $0.message.contains(base) }
    }

    private var message: String {
        guard let testName, testName.isEmpty == false else {
            return failureText
        }
        return "\(testName): \(failureText)"
    }
}
