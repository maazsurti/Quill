import Foundation

struct SigningSettingsService: Sendable {
    func settings(project: URL, target: String, configuration: String) async throws -> [String: String] {
        let command = ProcessCommand(
            "xcodebuild",
            [
                "-showBuildSettings", "-json",
                "-project", project.path,
                "-target", target,
                "-configuration", configuration,
            ],
            in: project.deletingLastPathComponent()
        )
        let (stream, handle) = ProcessService().stream(command)
        let timeout = Task {
            guard (try? await Task.sleep(for: .seconds(90))) != nil else { return }
            handle.cancel()
        }
        var lines: [String] = []
        var status: Int32 = -1
        for await output in stream {
            if Task.isCancelled {
                handle.cancel()
                break
            }
            switch output {
            case .lines(let batch):
                lines.append(contentsOf: batch)
            case .exit(let code):
                status = code
            }
        }
        timeout.cancel()

        guard status == 0,
              let data = SchemeService.jsonPayload(from: lines.joined(separator: "\n"))
        else {
            throw SigningSettingsError.unreadable(
                lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "xcodebuild failed"
            )
        }

        struct Entry: Decodable {
            let buildSettings: [String: String]
        }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        guard let settings = entries.first?.buildSettings else {
            throw SigningSettingsError.unreadable("No build settings returned.")
        }
        return settings
    }
}

enum SigningSettingsError: Error, LocalizedError {
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case let .unreadable(detail):
            "Could not read the signing settings. \(detail)"
        }
    }
}
