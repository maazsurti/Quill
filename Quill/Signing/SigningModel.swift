import Foundation
import Observation

@MainActor
@Observable
final class SigningModel {
    let container: XcodeContainer?
    let projectURL: URL

    private(set) var info: ProjectSigningInfo
    private(set) var identities: [SigningIdentity] = []
    private(set) var profiles: [SigningProfile] = []
    private(set) var teams: [SigningTeam] = []
    private(set) var settings: [String: [String: [String: String]]] = [:]
    private(set) var loadedTargets: Set<String> = []

    var selectedTarget: SigningTarget?
    var selectedConfiguration: String?
    var saveState: SaveState = .idle
    private(set) var isLoading = true
    private(set) var isApplying = false

    enum SaveState: Equatable {
        case idle
        case saved
        case failed(String)
    }

    private let dataService = SigningDataService()
    private let settingsService = SigningSettingsService()

    init(container: XcodeContainer?, projectURL: URL) {
        self.container = container
        self.projectURL = projectURL
        self.info = ProjectSigningInfo.load(from: container, projectURL: projectURL)
        self.selectedTarget = info.targets.first
        self.selectedConfiguration = info.targets.first?.configurations.first
    }

    var isEditable: Bool { info.isEditable }

    var readOnlyNote: String? {
        switch info.mode {
        case .editable:
            nil
        case let .generated(name):
            "This project is generated from \(name). Change signing there, then regenerate."
        case .swiftPackage:
            "Swift packages aren't signed."
        }
    }

    var target: SigningTarget? { selectedTarget }

    var configurations: [String] { selectedTarget?.configurations ?? [] }

    var profilesURL: URL {
        SigningDataService.profileDirectories[0]
    }

    func load() async {
        async let identities = dataService.identities()
        async let profiles = dataService.profiles()
        async let settingsLoaded = loadSettings()
        let (foundIdentities, foundProfiles) = await (identities, profiles)
        guard !Task.isCancelled else { return }
        self.identities = foundIdentities
        self.profiles = foundProfiles
        teams = dataService.teams(profiles: foundProfiles, identities: foundIdentities)
        await settingsLoaded
        guard !Task.isCancelled else { return }
        isLoading = false
    }

    func loadSettings() async {
        guard let target = selectedTarget else { return }
        let names = target.configurations
        guard !names.isEmpty else { return }
        var collected: [Int: [String: String]] = [:]
        await withTaskGroup(of: (Int, [String: String]?).self) { group in
            for (index, name) in zip(names.indices, names) {
                group.addTask { [settingsService] in
                    (index, try? await settingsService.settings(
                        project: target.projectURL,
                        target: target.name,
                        configuration: name
                    ))
                }
            }
            for await (index, value) in group {
                if let value { collected[index] = value }
            }
        }
        guard !Task.isCancelled else { return }
        var loaded: [String: [String: String]] = [:]
        loaded.reserveCapacity(names.count)
        for (index, name) in zip(names.indices, names) {
            if let value = collected[index] {
                loaded[name] = value
            }
        }
        settings[target.id] = loaded
        loadedTargets.insert(target.id)
    }

    func select(target: SigningTarget) {
        guard selectedTarget != target else { return }
        selectedTarget = target
        selectedConfiguration = target.configurations.first
        saveState = .idle
        if loadedTargets.contains(target.id) { return }
        Task { await loadSettings() }
    }

    func rawValue(_ key: String, configuration: String) -> String? {
        guard let target = selectedTarget else { return nil }
        return settings[target.id]?[configuration]?[key]
    }

    func value(_ key: String) -> String? {
        guard let target = selectedTarget else { return nil }
        let names = selectedConfiguration.map { [$0] } ?? target.configurations
        let values = names.compactMap { settings[target.id]?[$0]?[key] }
        guard let first = values.first, values.count == names.count, values.allSatisfy({ $0 == first }) else {
            return nil
        }
        return first
    }

    var resolvedSettings: [String: String] {
        guard let target = selectedTarget,
              let name = selectedConfiguration ?? target.configurations.first
        else { return [:] }
        return settings[target.id]?[name] ?? [:]
    }

    var isAutomatic: Bool {
        value("CODE_SIGN_STYLE")?.caseInsensitiveCompare("Automatic") == .orderedSame
    }

    var multipleStyles: Bool {
        value("CODE_SIGN_STYLE") == nil
    }

    var bundleID: String { value("PRODUCT_BUNDLE_IDENTIFIER") ?? "" }

    var teamID: String { value("DEVELOPMENT_TEAM") ?? "" }

    var platform: String { resolvedSettings["PLATFORM_NAME"] ?? resolvedSettings["SDKROOT"] ?? "" }

    var appliedProfileUUID: String {
        value("PROVISIONING_PROFILE_SPECIFIER") ?? ""
    }

    var matchingProfiles: [SigningProfile] {
        let bundleID = value("PRODUCT_BUNDLE_IDENTIFIER") ?? ""
        return profiles
            .filter { profile in
                let teamMatches = teamID.isEmpty || profile.teamID == teamID
                return teamMatches
                    && profile.matchesPlatform(platform)
                    && (bundleID.isEmpty || profile.covers(bundleID: bundleID))
            }
            .sorted { ($0.expiry ?? .distantPast) > ($1.expiry ?? .distantPast) }
    }

    var teamProfiles: [SigningProfile] {
        let bundleID = value("PRODUCT_BUNDLE_IDENTIFIER") ?? ""
        let applied = appliedProfile
        return profiles
            .filter { profile in
                if let applied, profile.uuid == applied.uuid { return true }
                let teamMatches = teamID.isEmpty || profile.teamID == teamID
                return teamMatches
                    && profile.matchesPlatform(platform)
                    && (bundleID.isEmpty || profile.covers(bundleID: bundleID))
            }
            .sorted { ($0.expiry ?? .distantPast) > ($1.expiry ?? .distantPast) }
    }

    var appliedProfile: SigningProfile? {
        let uuid = appliedProfileUUID
        guard !uuid.isEmpty else { return nil }
        return profiles.first { $0.uuid == uuid || $0.name == uuid }
    }

    func identities(for profile: SigningProfile?) -> [SigningIdentity] {
        guard let profile, !profile.certificateSHA1s.isEmpty else { return identities }
        return identities.filter { profile.certificateSHA1s.contains($0.sha1) }
    }

    var appliedIdentity: SigningIdentity? {
        let name = value("CODE_SIGN_IDENTITY") ?? ""
        guard !name.isEmpty, name != "-" else { return nil }
        if let exact = identities.first(where: { $0.name == name }) { return exact }
        if let profile = appliedProfile, let match = identities(for: profile).first {
            return match
        }
        guard !teamID.isEmpty else { return nil }
        return identities.first { $0.teamID == teamID }
    }

    func certificateStatus(_ identity: SigningIdentity?) -> SigningStatus {
        guard let identity else {
            if isAutomatic {
                return .neutral("Xcode picks the certificate when you build.")
            }
            return .problem(teamID.isEmpty
                ? "No signing certificate is installed."
                : "No signing certificate for this team is installed.")
        }
        guard let expiry = identity.expiry else { return .neutral("Expiry unknown") }
        if expiry < Date() {
            return .problem("The certificate expired on \(Self.dateFormatter.string(from: expiry)).")
        }
        if expiry.timeIntervalSinceNow < 30 * 86_400 {
            return .expiring
        }
        return .valid
    }

    func profileStatus() -> SigningStatus {
        guard !isAutomatic else {
            if let profile = appliedProfile, let expiry = profile.expiry, expiry > Date() {
                return .valid
            }
            return .neutral("Xcode creates or updates the profile when you build.")
        }
        guard !appliedProfileUUID.isEmpty else {
            return .neutral("No profile is set. Xcode uses the team's default profile.")
        }
        guard let profile = appliedProfile else {
            return .problem("The selected profile is not on this Mac.")
        }
        if let expiry = profile.expiry, expiry < Date() {
            return .problem("The profile expired on \(Self.dateFormatter.string(from: expiry)).")
        }
        let bundleID = value("PRODUCT_BUNDLE_IDENTIFIER") ?? ""
        if !bundleID.isEmpty, !profile.covers(bundleID: bundleID) {
            return .problem("The profile does not cover \(bundleID).")
        }
        if !profile.certificateSHA1s.isEmpty,
           !identities.contains(where: { profile.certificateSHA1s.contains($0.sha1) }) {
            return .problem("The profile's certificate is not installed with its private key.")
        }
        if let expiry = profile.expiry, expiry.timeIntervalSinceNow < 30 * 86_400 {
            return .expiring
        }
        return .valid
    }

    func apply(_ changes: SigningChanges) async {
        guard let target = selectedTarget, isEditable, !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        let names = selectedConfiguration.map { [$0] } ?? target.configurations
        do {
            try SigningWriter.write(changes: changes, target: target, configurations: names)
            await loadSettings()
            saveState = .saved
        } catch {
            saveState = .failed(error.localizedDescription)
        }
    }

    func applyBundleID(_ value: String, targetName: String) async {
        guard Self.isValidBundleID(value) else {
            saveState = .failed("Use letters, numbers, dots and dashes in the bundle identifier.")
            return
        }
        await apply(SigningChanges(bundleID: value))
    }

    static func isValidBundleID(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        guard value.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        guard !value.hasPrefix("."), !value.hasSuffix("."), !value.contains("..") else { return false }
        return value.split(separator: ".").count >= 2
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()
}
