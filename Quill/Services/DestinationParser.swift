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
                  let platform = fields["platform"],
                  let name = fields["name"]
            else { continue }
            guard Constants.platforms.contains(platform) else { continue }
            guard id.hasPrefix(Constants.placeholderPrefix) == false else { continue }
            if let variant = fields["variant"], variant.hasPrefix(Constants.designedForPrefix) {
                continue
            }

            let isSimulator = platform == Constants.simulatorPlatform
            let destination = Destination(
                id: id,
                name: name,
                kind: isSimulator ? .simulator : .device,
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
                return lhs.kind == .device
            }
            guard lhs.osVersion == rhs.osVersion else {
                return lhs.osVersion.compare(rhs.osVersion, options: .numeric) == .orderedDescending
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

private enum Constants {
    static let availableHeaders = ["Available destinations", "Destinations compatible with"]
    static let ineligibleHeaders = ["Ineligible destinations", "Destinations incompatible with"]
    static let platforms: Set<String> = ["iOS", "iOS Simulator"]
    static let simulatorPlatform = "iOS Simulator"
    static let placeholderPrefix = "dvtdevice-"
    static let designedForPrefix = "Designed for"
    static var fieldKey: Regex<(Substring, Substring)> {
        #/(?:^|,\s*)(platform|arch|variant|id|OS|name|error):/#
    }
}
