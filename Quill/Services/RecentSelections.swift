import Foundation

enum RecentSelections {
    enum Kind: String {
        case schemes = "recentSchemes"
        case destinations = "recentDestinations"
    }

    static let limit = 3

    static func list(_ kind: Kind) -> [String] {
        UserDefaults.standard.stringArray(forKey: kind.rawValue) ?? []
    }

    static func record(_ value: String, as kind: Kind) {
        var values = list(kind).filter { $0 != value }
        values.insert(value, at: 0)
        UserDefaults.standard.set(Array(values.prefix(8)), forKey: kind.rawValue)
    }

    static func available(_ kind: Kind, in candidates: [String]) -> [String] {
        let present = Set(candidates)
        return Array(list(kind).filter { present.contains($0) }.prefix(limit))
    }
}
