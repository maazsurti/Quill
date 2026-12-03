import Foundation

struct ThirdPartyProject: Identifiable, Hashable {
    let name: String
    let copyright: String
    let source: URL?
    let licenceName: String
    let licenceText: String

    var id: String { name }
}

enum ThirdPartyNotices {
    static let resourceName = "THIRD_PARTY_NOTICES"

    static var projects: [ThirdPartyProject] {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return parse(text).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parse(_ text: String) -> [ThirdPartyProject] {
        text.components(separatedBy: "\n## ").dropFirst().compactMap(project(from:))
    }

    private static func project(from section: String) -> ThirdPartyProject? {
        let lines = section.components(separatedBy: "\n")
        guard let name = lines.first?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }

        let copyrightLine = lines.first { $0.hasPrefix("Copyright") }?
            .trimmingCharacters(in: .whitespaces) ?? ""

        let sourceLine = lines.first { $0.hasPrefix("Source:") }?
            .dropFirst("Source:".count)
            .trimmingCharacters(in: .whitespaces) ?? ""
        let source = URL(string: sourceLine)

        guard let licenceIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "Licence:" })
        else { return nil }

        let licence = lines[(licenceIndex + 1)...]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let licenceName = Self.licenceName(from: licence)
        guard !licence.isEmpty else { return nil }

        return ThirdPartyProject(
            name: name,
            copyright: copyrightLine,
            source: source,
            licenceName: licenceName,
            licenceText: licence
        )
    }
}

extension ThirdPartyNotices {
    fileprivate static func licenceName(from text: String) -> String {
        if text.contains("MIT License") || text.contains("MIT Licence") { return "MIT License" }
        if text.contains("BSD 3-Clause") { return "BSD 3-Clause License" }
        if text.contains("Apache License") { return "Apache License 2.0" }
        if text.contains("Apache Licence") { return "Apache License 2.0" }
        return "Licence"
    }
}
