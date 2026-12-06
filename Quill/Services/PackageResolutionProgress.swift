import Foundation

struct PackageResolutionUpdate: Sendable, Equatable {
    enum State: Sendable, Equatable {
        case fetching
        case resolved(version: String)
        case failed(message: String)
    }

    let identity: String
    let state: State
}

actor PackageResolutionProgress {
    private var identities: Set<String> = []
    private var failed: Set<String> = []
    private var inSummary = false

    func begin(identities: [String]) {
        self.identities = Set(identities.map { $0.lowercased() })
        failed = []
        inSummary = false
    }

    func consume(_ lines: [String]) -> [PackageResolutionUpdate] {
        var updates: [PackageResolutionUpdate] = []
        for line in lines {
            updates.append(contentsOf: parse(line))
        }
        return updates
    }

    private func parse(_ line: String) -> [PackageResolutionUpdate] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        if trimmed == "Resolved source packages:" {
            inSummary = true
            return []
        }
        if inSummary {
            guard let update = summaryUpdate(trimmed) else {
                inSummary = false
                return []
            }
            return [update]
        }
        if let update = progressUpdate(trimmed) {
            return [update]
        }
        return failureUpdates(trimmed)
    }

    private func progressUpdate(_ line: String) -> PackageResolutionUpdate? {
        if line.hasPrefix("Fetching from ") {
            return update(location: String(line.dropFirst("Fetching from ".count)), state: .fetching)
        }
        if line.hasPrefix("Updating from ") {
            return update(location: String(line.dropFirst("Updating from ".count)), state: .fetching)
        }
        if line.hasPrefix("Fetched "), let range = line.range(of: " from cache") {
            let location = String(line[line.index(line.startIndex, offsetBy: "Fetched ".count)..<range.lowerBound])
            return update(location: location, state: .fetching)
        }
        if line.hasPrefix("Creating working copy of package ") {
            let name = unquoted(String(line.dropFirst("Creating working copy of package ".count)))
            guard let identity = identity(forName: name) else { return nil }
            return PackageResolutionUpdate(identity: identity, state: .fetching)
        }
        if line.hasPrefix("Checking out "),
           let resolved = checkoutUpdate(line) {
            return resolved
        }
        if line.hasPrefix("Working copy of "), let range = line.range(of: " resolved at ") {
            let location = String(line[line.index(line.startIndex, offsetBy: "Working copy of ".count)..<range.lowerBound])
            let version = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return update(location: location, state: .resolved(version: version))
        }
        return nil
    }

    private func checkoutUpdate(_ line: String) -> PackageResolutionUpdate? {
        let rest = line.dropFirst("Checking out ".count)
        guard let ofPackage = rest.range(of: " of package ") else { return nil }
        let version = String(rest[..<ofPackage.lowerBound]).trimmingCharacters(in: .whitespaces)
        let name = unquoted(String(rest[ofPackage.upperBound...]))
        guard !version.isEmpty,
              let identity = identity(forName: name)
        else { return nil }
        return PackageResolutionUpdate(identity: identity, state: .resolved(version: version))
    }

    private func summaryUpdate(_ line: String) -> PackageResolutionUpdate? {
        guard let at = line.range(of: " @ ", options: .backwards),
              let colon = line.range(of: ": ")
        else { return nil }
        let name = String(line[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
        let location = String(line[colon.upperBound..<at.lowerBound]).trimmingCharacters(in: .whitespaces)
        let version = String(line[at.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !version.isEmpty else { return nil }
        let identity = Self.identity(from: location) ?? identity(forName: name)
        guard let identity else { return nil }
        return PackageResolutionUpdate(identity: identity, state: .resolved(version: version))
    }

    private func failureUpdates(_ line: String) -> [PackageResolutionUpdate] {
        let lowercased = line.lowercased()
        guard lowercased.contains("could not resolve package dependencies")
            || lowercased.contains("failed to resolve dependencies")
            || lowercased.contains("dependencies could not be resolved")
            || lowercased.contains("no versions of")
        else { return [] }
        let message = failureMessage(line)
        var matched = Array(identities).filter { lowercased.contains($0) }
        for name in quotedNames(in: line) where !matched.contains(name) {
            matched.append(name)
        }
        var updates: [PackageResolutionUpdate] = []
        for identity in matched where !failed.contains(identity) {
            failed.insert(identity)
            updates.append(PackageResolutionUpdate(identity: identity, state: .failed(message: message)))
        }
        return updates
    }

    private func quotedNames(in line: String) -> [String] {
        var names: [String] = []
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "'"),
              let close = rest[rest.index(after: open)...].firstIndex(of: "'") {
            let name = String(rest[rest.index(after: open)..<close]).lowercased()
            if !name.isEmpty { names.append(name) }
            rest = rest[rest.index(after: close)...]
        }
        return names
    }

    private func failureMessage(_ line: String) -> String {
        var message = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["xcodebuild: error: ", "error: "] where message.hasPrefix(prefix) {
            message = String(message.dropFirst(prefix.count))
        }
        let prefix = "Failed to resolve dependencies "
        if message.hasPrefix(prefix) {
            message = String(message.dropFirst(prefix.count))
        }
        return message.trimmingCharacters(in: .whitespaces)
    }

    private func update(location: String, state: PackageResolutionUpdate.State) -> PackageResolutionUpdate? {
        guard let identity = Self.identity(from: location) else { return nil }
        return PackageResolutionUpdate(identity: identity, state: state)
    }

    private func identity(forName name: String) -> String? {
        let lowered = name.trimmingCharacters(in: .whitespaces).lowercased()
        return lowered.isEmpty ? nil : lowered
    }

    private func unquoted(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: " \u{2018}\u{2019}'\" "))
    }

    nonisolated static func identity(from location: String) -> String? {
        let path: String
        if let url = URL(string: location), url.scheme != nil {
            path = url.path
        } else {
            path = location
        }
        var name = (path as NSString).lastPathComponent
        if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
        let identity = name.lowercased()
        return identity.isEmpty ? nil : identity
    }
}
