import Foundation

struct SigningTarget: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case application
        case appClip
        case widget
        case appExtension
        case watch
        case other

        var systemImage: String {
            switch self {
            case .application: "app.badge"
            case .appClip: "appclip"
            case .widget: "widget.small"
            case .appExtension: "puzzlepiece.extension"
            case .watch: "applewatch"
            case .other: "shippingbox"
            }
        }

        var title: String {
            switch self {
            case .application: "App"
            case .appClip: "App Clip"
            case .widget: "Widget"
            case .appExtension: "Extension"
            case .watch: "Watch App"
            case .other: "Target"
            }
        }
    }

    let name: String
    let kind: Kind
    let productType: String
    let projectURL: URL
    let configurations: [String]

    var id: String { projectURL.path + "/" + name }

    static func kind(for productType: String, name: String) -> Kind {
        if productType == "com.apple.product-type.application.on-demand-install-capable" {
            return .appClip
        }
        if productType.hasPrefix("com.apple.product-type.application.watchapp") {
            return .watch
        }
        if productType.contains("watchkit") {
            return .watch
        }
        if productType == "com.apple.product-type.application.messages" {
            return .application
        }
        if productType == "com.apple.product-type.application" {
            return name.lowercased().contains("widget") ? .widget : .application
        }
        if productType.contains("app-extension") || productType.contains("extensionkit") {
            return name.lowercased().contains("widget") ? .widget : .appExtension
        }
        return .other
    }

    static func isSignable(productType: String) -> Bool {
        switch productType {
        case "com.apple.product-type.application",
             "com.apple.product-type.application.on-demand-install-capable",
             "com.apple.product-type.application.messages",
             "com.apple.product-type.application.watchapp",
             "com.apple.product-type.application.watchapp2",
             "com.apple.product-type.application.watchapp2-container",
             "com.apple.product-type.app-extension",
             "com.apple.product-type.app-extension.messages",
             "com.apple.product-type.app-extension.intents-service",
             "com.apple.product-type.extensionkit-extension",
             "com.apple.product-type.watchkit-extension",
             "com.apple.product-type.watchkit2-extension",
             "com.apple.product-type.xpc-service":
            true
        default:
            false
        }
    }
}

struct SigningTeam: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

struct SigningIdentity: Identifiable, Hashable, Sendable {
    let sha1: String
    let name: String
    let teamID: String?
    let expiry: Date?
    let hasPrivateKey: Bool

    var id: String { sha1 }
}

struct SigningProfile: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case development = "Development"
        case adHoc = "Ad Hoc"
        case appStore = "App Store"
        case enterprise = "Enterprise"
    }

    let uuid: String
    let name: String
    let teamID: String
    let teamName: String?
    let bundleIDPattern: String
    let expiry: Date?
    let deviceCount: Int?
    let provisionsAllDevices: Bool
    let certificateSHA1s: [String]
    let platform: String
    let kind: Kind
    let fileURL: URL

    var id: String { uuid }

    func covers(bundleID: String) -> Bool {
        if bundleIDPattern == "*" { return true }
        if bundleIDPattern.hasSuffix(".*") {
            return bundleID.hasPrefix(String(bundleIDPattern.dropLast()))
        }
        return bundleIDPattern == bundleID
    }

    func matchesPlatform(_ platform: String) -> Bool {
        let profile = self.platform.lowercased()
        guard !profile.isEmpty else { return true }
        let wanted = platform.lowercased()
        if profile.contains("osx") || profile.contains("macos") {
            return wanted.contains("macos")
        }
        return wanted.contains("iphone") || wanted.contains("ios") || wanted.isEmpty
    }
}

enum SigningStatus: Equatable, Sendable {
    case valid
    case expiring
    case problem(String)
    case neutral(String)

    var systemImage: String {
        switch self {
        case .valid: "checkmark.seal.fill"
        case .expiring: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        case .neutral: "info.circle.fill"
        }
    }

    var isProblem: Bool {
        if case .problem = self { return true }
        return false
    }
}

struct SigningValues: Equatable, Sendable {
    var automatic: Bool
    var teamID: String
    var bundleID: String
    var profileUUID: String
    var identityName: String

    static func from(_ settings: [String: String]) -> SigningValues {
        let style = settings["CODE_SIGN_STYLE"] ?? "Automatic"
        return SigningValues(
            automatic: style.caseInsensitiveCompare("Automatic") != .orderedSame ? false : true,
            teamID: settings["DEVELOPMENT_TEAM"] ?? "",
            bundleID: settings["PRODUCT_BUNDLE_IDENTIFIER"] ?? "",
            profileUUID: settings["PROVISIONING_PROFILE_SPECIFIER"] ?? "",
            identityName: settings["CODE_SIGN_IDENTITY"] ?? ""
        )
    }
}

struct SigningChanges: Sendable {
    var automatic: Bool?
    var teamID: String?
    var bundleID: String?
    var profileUUID: String?
    var identityName: String?
}

struct XcodeTeam: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let role: String?
}

struct XcodeAccount: Identifiable, Hashable, Sendable {
    let id: String
    let teams: [XcodeTeam]
}

struct AppStoreConnectKey: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var issuerID: String
    var keyID: String
    var createdAt: Date
}

enum AppStoreConnectValidation {
    static func issuerProblem(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: trimmed),
              uuid.uuidString.lowercased() == trimmed.lowercased()
        else {
            return "Enter the Issuer ID exactly as App Store Connect shows it, with dashes."
        }
        return nil
    }

    static func keyIDProblem(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10,
              trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else {
            return "A key ID is 10 letters and numbers."
        }
        return nil
    }

    static func keyID(fromFileName name: String) -> String? {
        guard name.hasPrefix("AuthKey_"), name.hasSuffix(".p8") else { return nil }
        let value = String(name.dropFirst("AuthKey_".count).dropLast(".p8".count))
        return keyIDProblem(value) == nil ? value : nil
    }

    static func pemProblem(_ pem: String) -> String? {
        let stripped = pem
            .replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !stripped.isEmpty, let der = Data(base64Encoded: stripped) else {
            return "Choose the .p8 file App Store Connect gave you. It starts with -----BEGIN PRIVATE KEY-----."
        }
        guard pem.contains("-----BEGIN PRIVATE KEY-----") else {
            return "This is not a PKCS#8 private key. Download the key again from App Store Connect."
        }
        let ecOID: [UInt8] = [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
        let p256OID: [UInt8] = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
        let bytes = [UInt8](der)
        guard bytes.contains(ecOID), bytes.contains(p256OID) else {
            return "This key is not an elliptic curve key. Download the key again from App Store Connect."
        }
        return nil
    }
}
