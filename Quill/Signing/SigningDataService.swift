import CryptoKit
import Foundation
import Security

struct SigningDataService: Sendable {
    static let profileDirectories: [URL] = {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return [
            home.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles", isDirectory: true),
            home.appendingPathComponent("Library/MobileDevice/Provisioning Profiles", isDirectory: true),
        ]
    }()

    func identities() async -> [SigningIdentity] {
        async let validList = ProcessService().capture(
            ProcessCommand("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])
        )
        async let certificateList = ProcessService().capture(
            ProcessCommand("/usr/bin/security", ["find-certificate", "-a", "-p", "-Z"])
        )
        let valid = await validList
        let certificates = await certificateList
        guard valid.succeeded else { return [] }

        let details = Self.certificateDetails(from: certificates.output)
        var seen: Set<String> = []
        var result: [SigningIdentity] = []
        for line in valid.output.split(separator: "\n") {
            guard let sha1 = Self.identitySHA1(in: String(line)), let name = Self.identityName(in: String(line)) else {
                continue
            }
            guard seen.insert(sha1).inserted else { continue }
            let detail = details[sha1]
            result.append(
                SigningIdentity(
                    sha1: sha1,
                    name: name,
                    teamID: detail?.teamID,
                    expiry: detail?.expiry,
                    hasPrivateKey: true
                )
            )
        }
        return result
    }

    func profiles() async -> [SigningProfile] {
        let files = Self.profileDirectories.flatMap { directory -> [URL] in
            (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
        }
        .filter { $0.pathExtension.lowercased() == "mobileprovision" }

        var byUUID: [String: SigningProfile] = [:]
        await withTaskGroup(of: SigningProfile?.self) { group in
            for file in files {
                group.addTask { await Self.profile(at: file) }
            }
            for await profile in group {
                guard let profile else { continue }
                byUUID[profile.uuid] = profile
            }
        }
        return byUUID.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func teams(profiles: [SigningProfile], identities: [SigningIdentity]) -> [SigningTeam] {
        var names: [String: String] = [:]
        for profile in profiles {
            guard let name = profile.teamName, !name.isEmpty else { continue }
            names[profile.teamID] = name
        }
        for team in Self.xcodeTeams() where names[team.id] == nil {
            names[team.id] = team.name
        }
        var ids = Set(names.keys)
        ids.formUnion(identities.compactMap(\.teamID))
        return ids
            .map { SigningTeam(id: $0, name: names[$0] ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func xcodeAccounts() -> [XcodeAccount] {
        let plist = Self.xcodePreferences()
        let lists = plist?["DVTDeveloperAccountManagerAppleIDLists"] as? [String: Any]
        let identifiers = lists?.values
            .compactMap { $0 as? [[String: Any]] }
            .flatMap { $0 }
            .compactMap { $0["identifier"] as? String } ?? []
        let teamMap = Self.teamEntriesByAccount()
        return identifiers.map { identifier in
            let teams = (teamMap[identifier] ?? []).map { entry in
                XcodeTeam(
                    id: entry.teamID,
                    name: entry.teamName,
                    role: entry.teamType.isEmpty ? nil : entry.teamType
                )
            }
            return XcodeAccount(id: identifier, teams: teams)
        }
    }

    private struct TeamEntry: Sendable {
        let teamID: String
        let teamName: String
        let teamType: String
    }

    private static func teamEntriesByAccount() -> [String: [TeamEntry]] {
        guard let plist = xcodePreferences(),
              let stored = plist["IDEProvisioningTeamByIdentifier"] as? [String: Any]
        else { return [:] }
        var result: [String: [TeamEntry]] = [:]
        for (account, value) in stored {
            guard let entries = value as? [[String: Any]] else { continue }
            result[account] = entries.compactMap { entry in
                guard let teamID = entry["teamID"] as? String else { return nil }
                return TeamEntry(
                    teamID: teamID,
                    teamName: entry["teamName"] as? String ?? teamID,
                    teamType: entry["teamType"] as? String ?? ""
                )
            }
        }
        return result
    }

    static func xcodeTeams() -> [SigningTeam] {
        accountTeams().map { SigningTeam(id: $0.id, name: $0.name) }
    }

    static func accountTeams() -> [XcodeTeam] {
        var seen: Set<String> = []
        var teams: [XcodeTeam] = []
        for entry in teamEntriesByAccount().values.flatMap({ $0 }) {
            guard seen.insert(entry.teamID).inserted else { continue }
            teams.append(
                XcodeTeam(
                    id: entry.teamID,
                    name: entry.teamName,
                    role: entry.teamType.isEmpty ? nil : entry.teamType
                )
            )
        }
        return teams.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func xcodePreferences() -> [String: Any]? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/com.apple.dt.Xcode.plist")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func identitySHA1(in line: String) -> String? {
        for word in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) where word.count == 40 {
            guard word.allSatisfy({ $0.isHexDigit }) else { continue }
            return word.uppercased()
        }
        return nil
    }

    private static func identityName(in line: String) -> String? {
        guard let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last else {
            return nil
        }
        return String(line[line.index(after: first)..<last])
    }

    private struct CertificateDetail: Sendable {
        let teamID: String?
        let expiry: Date?
    }

    private static func certificateDetails(from output: String) -> [String: CertificateDetail] {
        var details: [String: CertificateDetail] = [:]
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var index = 0
        while index < lines.count {
            guard lines[index].hasPrefix("SHA-1 hash: ") else {
                index += 1
                continue
            }
            let sha1 = String(lines[index].dropFirst("SHA-1 hash: ".count))
                .trimmingCharacters(in: .whitespaces)
                .uppercased()
            var pem = ""
            var cursor = index + 1
            if cursor < lines.count, lines[cursor].hasPrefix("-----BEGIN CERTIFICATE-----") {
                while cursor < lines.count {
                    pem += lines[cursor] + "\n"
                    if lines[cursor].hasPrefix("-----END CERTIFICATE-----") { break }
                    cursor += 1
                }
                if let detail = certificateDetail(from: pem) {
                    details[sha1] = detail
                }
            }
            index = cursor + 1
        }
        return details
    }

    private static func certificateDetail(from pem: String) -> CertificateDetail? {
        let base64 = pem
            .replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard let der = Data(base64Encoded: base64),
              let certificate = SecCertificateCreateWithData(nil, der as CFData)
        else { return nil }

        let oids: [CFString] = [kSecOIDX509V1ValidityNotAfter, kSecOIDX509V1SubjectName]
        guard let values = SecCertificateCopyValues(certificate, oids as CFArray, nil) as? [String: Any] else {
            return nil
        }
        let notAfter = (values[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any])?["value"] as? TimeInterval
        let subject = (values[kSecOIDX509V1SubjectName as String] as? [String: Any])?["value"] as? [[String: Any]]
        let teamID = subject?
            .first { ($0["label"] as? String) == "2.5.4.11" }
            .flatMap { $0["value"] as? String }
        return CertificateDetail(
            teamID: teamID,
            expiry: notAfter.map { Date(timeIntervalSinceReferenceDate: $0) }
        )
    }

    private static func profile(at file: URL) async -> SigningProfile? {
        let decoded = await ProcessService().capture(
            ProcessCommand("/usr/bin/security", ["cms", "-D", "-i", file.path])
        )
        guard decoded.succeeded,
              let data = decoded.output.data(using: .isoLatin1),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return nil }

        let name = plist["Name"] as? String ?? file.deletingPathExtension().lastPathComponent
        let uuid = plist["UUID"] as? String ?? file.deletingPathExtension().lastPathComponent
        let teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
        let teamName = plist["TeamName"] as? String
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        let applicationIdentifier = entitlements["application-identifier"] as? String ?? ""
        let prefix = applicationIdentifier.split(separator: ".").first.map(String.init) ?? teamID
        let pattern = applicationIdentifier.hasPrefix(prefix + ".")
            ? String(applicationIdentifier.dropFirst(prefix.count + 1))
            : applicationIdentifier
        let expiry = plist["ExpirationDate"] as? Date
        let devices = plist["ProvisionedDevices"] as? [String]
        let allDevices = plist["ProvisionsAllDevices"] as? Bool ?? false
        let getTaskAllow = entitlements["get-task-allow"] as? Bool ?? false
        let certificates = (plist["DeveloperCertificates"] as? [Data] ?? []).map { certificate -> String in
            Insecure.SHA1.hash(data: certificate).map { String(format: "%02X", $0) }.joined()
        }
        let platforms = plist["Platform"] as? [String] ?? []

        let kind: SigningProfile.Kind
        if getTaskAllow {
            kind = .development
        } else if allDevices {
            kind = .enterprise
        } else if devices != nil {
            kind = .adHoc
        } else {
            kind = .appStore
        }

        return SigningProfile(
            uuid: uuid,
            name: name,
            teamID: teamID,
            teamName: teamName,
            bundleIDPattern: pattern,
            expiry: expiry,
            deviceCount: devices?.count,
            provisionsAllDevices: allDevices,
            certificateSHA1s: certificates,
            platform: platforms.joined(separator: ","),
            kind: kind,
            fileURL: file
        )
    }
}
