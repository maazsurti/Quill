import Foundation

enum DestinationParser {
    static func parse(_ output: String, booted: Set<String> = []) -> [Destination] {
        var result: [Destination] = []
        var isInAvailable = false
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if Constants.availableHeaders.contains(where: line.hasPrefix) {
                isInAvailable = true
                continue
            }
            if Constants.ineligibleHeaders.contains(where: line.hasPrefix) {
                isInAvailable = false
                continue
            }
            guard isInAvailable, line.hasPrefix("{"), line.hasSuffix("}") else {
                continue
            }

            let fields = parseFields(line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces))
            guard let id = fields["id"],
                  let platformToken = fields["platform"],
                  let name = fields["name"]
            else { continue }
            guard let platform = Destination.Platform(
                name: platformToken.replacingOccurrences(of: Constants.simulatorSuffix, with: "")
            ) else { continue }
            guard id.hasPrefix(Constants.placeholderPrefix) == false else { continue }
            if let variant = fields["variant"], variant.hasPrefix(Constants.designedForPrefix) {
                continue
            }

            let isSimulator = platformToken.hasSuffix(Constants.simulatorSuffix)
            let kind: Destination.Kind = platform == .macOS ? .macOS : (isSimulator ? .simulator : .device)
            let destination = Destination(
                id: id,
                name: name,
                kind: kind,
                platform: platform,
                osVersion: fields["OS"] ?? "",
                isBooted: isSimulator ? booted.contains(id) : true
            )
            if result.contains(where: { $0.id == destination.id }) == false {
                result.append(destination)
            }
        }
        return sorted(result)
    }

    static func parseFields(_ body: String) -> [String: String] {
        let matches = body.matches(of: Constants.fieldKey)
        var fields: [String: String] = [:]
        for (index, match) in matches.enumerated() {
            let valueEnd = index + 1 < matches.count ? matches[index + 1].range.lowerBound : body.endIndex
            fields[String(match.1)] = body[match.range.upperBound..<valueEnd].trimmingCharacters(in: .whitespaces)
        }
        return fields
    }

    static func sorted(_ destinations: [Destination]) -> [Destination] {
        destinations.sorted { lhs, rhs in
            guard lhs.kind == rhs.kind else {
                return rank(lhs.kind) < rank(rhs.kind)
            }
            guard lhs.osVersion == rhs.osVersion else {
                return lhs.osVersion.compare(rhs.osVersion, options: .numeric) == .orderedDescending
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func rank(_ kind: Destination.Kind) -> Int {
        switch kind {
        case .device: 0
        case .macOS: 1
        case .simulator: 2
        }
    }
}

private enum Constants {
    static let availableHeaders = ["Available destinations", "Destinations compatible with"]
    static let ineligibleHeaders = ["Ineligible destinations", "Destinations incompatible with"]
    static let simulatorSuffix = " Simulator"
    static let designedForPrefix = "Designed for"
    static let placeholderPrefix = "dvtdevice-"
    static var fieldKey: Regex<(Substring, Substring)> {
        #/(?:^|,\s*)(platform|arch|variant|id|OS|name|error):/#
    }
}
