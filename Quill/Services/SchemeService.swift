import Foundation

public enum SchemeServiceError: Error, LocalizedError, Sendable {
    case unreadableOutput(String)

    public var errorDescription: String? {
        switch self {
        case let .unreadableOutput(detail):
            "Could not read the scheme list from xcodebuild. \(detail)"
        }
    }
}

public enum SchemeService {
    public static func schemes(for container: XcodeContainer) async throws -> [String] {
        let output = try await ProcessService().stdout(
            ProcessCommand("xcodebuild", container.xcodebuildArguments + ["-list", "-json"], in: container.workingDirectory)
        )
        guard let data = jsonPayload(from: output) else {
            throw SchemeServiceError.unreadableOutput(String(output.suffix(400)))
        }

        struct Payload: Decodable {
            struct Container: Decodable {
                let schemes: [String]?
            }
            let project: Container?
            let workspace: Container?
        }

        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let schemes = payload.project?.schemes ?? payload.workspace?.schemes ?? []
        return schemes
    }

    static func jsonPayload(from output: String) -> Data? {
        let objectStart = output.firstIndex(of: "{")
        let arrayStart = output.firstIndex(of: "[")
        let start: String.Index
        switch (objectStart, arrayStart) {
        case let (object?, array?):
            start = min(object, array)
        case let (object?, nil):
            start = object
        case let (nil, array?):
            start = array
        case (nil, nil):
            return nil
        }

        let end: String.Index
        if output[start] == "[" {
            guard let closing = output.lastIndex(of: "]") else { return nil }
            end = closing
        } else {
            guard let closing = output.lastIndex(of: "}") else { return nil }
            end = closing
        }
        guard start < end else { return nil }
        return String(output[start...end]).data(using: .utf8)
    }
}
