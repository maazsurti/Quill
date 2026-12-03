import Foundation

public struct SigningTeam: Sendable, Hashable, Identifiable {
    public let identifier: String
    public let name: String

    public var id: String { identifier }

    public var displayName: String {
        name.isEmpty ? identifier : "\(name) (\(identifier))"
    }
}

public enum SigningTeams {
    public static func load() -> [SigningTeam] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-identity", "-v", "-p", "codesigning"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var teams: [String: SigningTeam] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let open = line.firstIndex(of: "\""), let close = line.lastIndex(of: "\""), open < close else { continue }
            let label = line[line.index(after: open)..<close]
            let parts = label.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2 else { continue }
            let team = teamIdentifier(for: String(label))
            let organization = organizationName(for: String(label))
            guard let team, !team.isEmpty else { continue }
            if teams[team] == nil {
                teams[team] = SigningTeam(identifier: team, name: organization)
            }
        }
        return teams.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func teamIdentifier(for label: String) -> String? {
        guard let open = label.lastIndex(of: "("), let close = label.lastIndex(of: ")"), open < close else {
            return nil
        }
        return String(label[label.index(after: open)..<close])
    }

    private static func organizationName(for label: String) -> String {
        guard let colon = label.firstIndex(of: ":") else { return label }
        let name = label[label.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard let open = name.lastIndex(of: "("), let close = name.lastIndex(of: ")"), open < close else {
            return name
        }
        return String(name[name.startIndex..<open]).trimmingCharacters(in: .whitespaces)
    }
}
