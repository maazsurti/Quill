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
    @State private var issuerProblem: String?
    @State private var keyIDProblem: String?
    @State private var fileProblem: String?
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

    private var hasStoredKey: Bool {
        key != nil && pem.isEmpty
    }

    private var canSave: Bool {
        AppStoreConnectValidation.issuerProblem(issuerID) == nil
            && AppStoreConnectValidation.keyIDProblem(keyID) == nil
            && (hasStoredKey || AppStoreConnectValidation.pemProblem(pem) == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(key == nil ? "Add App Store Connect Key" : "Edit App Store Connect Key")
                .font(.title3.weight(.semibold))

            Form {
                Section {
                    field("Name") {
                        TextField("", text: $name, prompt: Text("Team or project"))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .accessibilityIdentifier("key.name")
                    }

                    field("Issuer ID", error: issuerProblem) {
                        TextField("", text: $issuerID, prompt: Text("Issuer ID"))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .accessibilityIdentifier("key.issuer")
                    }

                    field("Key ID", error: keyIDProblem) {
                        TextField("", text: $keyID, prompt: Text("Key ID"))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .accessibilityIdentifier("key.keyID")
                    }

                    fileField
                }

                if let verifyResult {
                    Section {
                        Text(verifyResult)
                            .font(.callout)
                            .foregroundStyle(verifyOK ? .green : .red)
                            .accessibilityIdentifier("key.verifyResult")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack(spacing: 8) {
                Button(verifying ? "Verifying…" : "Verify") {
                    verify()
                }
                .buttonStyle(.glass)
                .disabled(verifying || !canSave)
                .accessibilityIdentifier("key.verify")

                Spacer(minLength: 0)

                Button("Cancel") {
                    onClose()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") { save() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(verifying)
                    .accessibilityIdentifier("key.save")
            }
        }
        .padding(20)
        .frame(width: 480)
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
                fileProblem = problem
                return
            }
            pem = text
            pemFileName = url.lastPathComponent
            fileProblem = nil
            verifyResult = nil
            if let detected = AppStoreConnectValidation.keyID(fromFileName: url.lastPathComponent), keyID.isEmpty {
                keyID = detected
            }
        } catch {
            fileProblem = "Could not read the file. \(error.localizedDescription)"
        }
    }

    private func save() {
        issuerProblem = AppStoreConnectValidation.issuerProblem(issuerID)
        keyIDProblem = AppStoreConnectValidation.keyIDProblem(keyID)
        fileProblem = hasStoredKey ? nil : AppStoreConnectValidation.pemProblem(pem)
        guard issuerProblem == nil, keyIDProblem == nil, fileProblem == nil else { return }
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
            fileProblem = error.localizedDescription
        }
    }

    private func verify() {
        let pemText: String?
        if !pem.isEmpty {
            pemText = pem
        } else if let key {
            pemText = store.secret(for: key)
        } else {
            pemText = nil
        }
        guard let pemText else {
            fileProblem = AppStoreConnectError.invalidKey.localizedDescription
            return
        }
        verifying = true
        verifyResult = nil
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

    private func field<Content: View>(
        _ label: String,
        error: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        LabeledContent(label) {
            VStack(alignment: .leading, spacing: 2) {
                content()
                    .frame(width: 240)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .frame(width: 240, alignment: .leading)
                        .accessibilityIdentifier("key.error")
                }
            }
        }
    }

    private var fileField: some View {
        LabeledContent("Private Key") {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(pemFileName.isEmpty ? "No file chosen" : pemFileName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(pemFileName.isEmpty ? .secondary : .primary)
                    Spacer(minLength: 0)
                    Button("Choose…") { chooseKeyFile() }
                        .accessibilityIdentifier("key.chooseFile")
                }
                .frame(width: 240)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }

                if let fileProblem {
                    Text(fileProblem)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .frame(width: 240, alignment: .leading)
                        .accessibilityIdentifier("key.error")
                }
            }
        }
    }
}
