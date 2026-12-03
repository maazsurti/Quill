import CryptoKit
import Foundation

enum AppStoreConnectError: Error, LocalizedError {
    case invalidKey
    case tokenFailed
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidKey:
            "The stored private key could not be read. Add the key again."
        case .tokenFailed:
            "Could not sign the request with this key."
        case let .http(status, detail):
            status == 401 || status == 403
                ? "App Store Connect refused the key. Check the Issuer ID and Key ID."
                : "App Store Connect returned \(status). \(detail)"
        }
    }
}

struct AppStoreConnectService: Sendable {
    func token(issuerID: String, keyID: String, pem: String, now: Date = Date()) throws -> String {
        guard let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else {
            throw AppStoreConnectError.invalidKey
        }
        let header = ["alg": "ES256", "kid": keyID, "typ": "JWT"]
        let payload: [String: Any] = [
            "iss": issuerID,
            "iat": Int(now.timeIntervalSince1970),
            "exp": Int(now.timeIntervalSince1970) + 1_200,
            "aud": "appstoreconnect-v1",
        ]
        guard let headerData = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]),
              let payloadData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        else { throw AppStoreConnectError.tokenFailed }
        let signingInput = Self.base64URL(headerData) + "." + Self.base64URL(payloadData)
        guard let signature = try? key.signature(for: Data(signingInput.utf8)) else {
            throw AppStoreConnectError.tokenFailed
        }
        return signingInput + "." + Self.base64URL(signature.rawRepresentation)
    }

    func verify(issuerID: String, keyID: String, pem: String) async throws {
        let token = try token(issuerID: issuerID, keyID: keyID, pem: pem)
        var request = URLRequest(url: URL(string: "https://api.appstoreconnect.apple.com/v1/apps?limit=1")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw AppStoreConnectError.http(http.statusCode, text)
        }
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

struct BuildKeyFile: Sendable {
    let url: URL
    let keyID: String
    let issuerID: String

    static func create(keyID: String, issuerID: String, pem: String) throws -> BuildKeyFile {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuillBuildKeys", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let url = directory.appendingPathComponent("AuthKey_\(keyID).p8")
        try Data(pem.utf8).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return BuildKeyFile(url: url, keyID: keyID, issuerID: issuerID)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
