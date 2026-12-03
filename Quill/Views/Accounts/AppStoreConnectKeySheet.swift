import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppStoreConnectKeySheet: View {
    @Bindable var store: AppStoreConnectKeyStore
    let key: AppStoreConnectKey?
    let onClose: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var issuerID: String
    @State private var keyID: String
    @State private var pem: String
    @State private var pemFileName: String
    @State private var issue: String?
    @State private var verifying = false
    @State private var verifyResult: String?
    @State private var verifyOK = false

    init(store: AppStoreConnectKeyStore, key: AppStoreConnectKey?, onClose: @escaping () -> Void) {
        self.store = store
        self.key = key
        self.onClose = onClose
        _name = State(initialValue: key?.name ?? "")
        _issuerID = State(initialValue: key?.issuerID ?? "")
        _keyID = State(initialValue: key?.keyID ?? "")
        _pem = State(initialValue: "")
        _pemFileName = State(initialValue: key == nil ? "" : "Stored in Keychain")
    }

    private var canSave: Bool {
        AppStoreConnectValidation.issuerProblem(issuerID) == nil
            && AppStoreConnectValidation.keyIDProblem(keyID) == nil
            && (key != nil || AppStoreConnectValidation.pemProblem(pem) == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(key == nil ? "Add App Store Connect Key" : "Edit App Store Connect Key")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Name") {
                        TextField("Team or project", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("key.name")
                    }
                    LabeledContent("Issuer ID") {
                        TextField("00000000-0000-0000-0000-000000000000", text: $issuerID)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("key.issuer")
                    }
                    LabeledContent("Key ID") {
                        TextField("ABCDE12345", text: $keyID)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("key.keyID")
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Private Key") {
                        HStack(spacing: 8) {
                            Text(pemFileName.isEmpty ? "No file chosen" : pemFileName)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .foregroundStyle(pemFileName.isEmpty ? .secondary : .primary)
                            Button("Choose…") { chooseKeyFile() }
                                .accessibilityIdentifier("key.chooseFile")
                        }
                    }
                }
            }

            if let issue {
                Text(issue)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("key.error")
            } else if let verifyResult {
                Text(verifyResult)
                    .font(.callout)
                    .foregroundStyle(verifyOK ? .green : .red)
                    .accessibilityIdentifier("key.verifyResult")
            }

            HStack(spacing: 8) {
                Button(verifying ? "Verifying…" : "Verify") {
                    verify()
                }
                .disabled(!canSave || verifying || key == nil && pem.isEmpty)
                .accessibilityIdentifier("key.verify")

                Spacer(minLength: 0)

                Button("Cancel") {
                    onClose()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .accessibilityIdentifier("key.save")
            }
        }
        .padding(20)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseKeyFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "p8") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            if let problem = AppStoreConnectValidation.pemProblem(text) {
                issue = problem
                return
            }
            pem = text
            pemFileName = url.lastPathComponent
            issue = nil
            verifyResult = nil
            if let detected = AppStoreConnectValidation.keyID(fromFileName: url.lastPathComponent), keyID.isEmpty {
                keyID = detected
            }
        } catch {
            issue = "Could not read the file. \(error.localizedDescription)"
        }
    }

    private func save() {
        if let problem = AppStoreConnectValidation.issuerProblem(issuerID) {
            issue = problem
            return
        }
        if let problem = AppStoreConnectValidation.keyIDProblem(keyID) {
            issue = problem
            return
        }
        if key == nil, let problem = AppStoreConnectValidation.pemProblem(pem) {
            issue = problem
            return
        }
        do {
            if let key {
                let updated = AppStoreConnectKey(
                    id: key.id,
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? key.keyID : name,
                    issuerID: issuerID.trimmingCharacters(in: .whitespacesAndNewlines),
                    keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
                    createdAt: key.createdAt
                )
                try store.update(updated, pem: pem.isEmpty ? nil : pem)
            } else {
                try store.add(name: name, issuerID: issuerID, keyID: keyID, pem: pem)
            }
            onClose()
            dismiss()
        } catch {
            issue = error.localizedDescription
        }
    }

    private func verify() {
        guard let pemText = key == nil ? pem : store.secret(for: key!) ?? (pem.isEmpty ? nil : pem) else {
            issue = AppStoreConnectError.invalidKey.localizedDescription
            return
        }
        verifying = true
        verifyResult = nil
        issue = nil
        let issuer = issuerID
        let id = keyID
        Task {
            do {
                try await AppStoreConnectService().verify(issuerID: issuer, keyID: id, pem: pemText)
                verifyOK = true
                verifyResult = "The key works."
            } catch {
                verifyOK = false
                verifyResult = error.localizedDescription
            }
            verifying = false
        }
    }
}
