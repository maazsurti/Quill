import AppKit
import SwiftUI

struct AccountsSettingsView: View {
    @State private var store = AppStoreConnectKeyStore.shared
    @State private var editingKey: AppStoreConnectKey?
    @State private var isAddingKey = false
    @State private var accounts: [XcodeAccount] = []
    @State private var loadedAccounts = false

    var body: some View {
        Form {
            xcodeSection
            appStoreConnectSection
        }
        .formStyle(.grouped)
        .task {
            guard !loadedAccounts else { return }
            accounts = SigningDataService().xcodeAccounts()
            loadedAccounts = true
        }
        .sheet(isPresented: $isAddingKey) {
            AppStoreConnectKeySheet(store: store, key: nil) { isAddingKey = false }
        }
        .sheet(item: $editingKey) { key in
            AppStoreConnectKeySheet(store: store, key: key) { editingKey = nil }
        }
    }

    private var xcodeSection: some View {
        Section {
            if accounts.isEmpty {
                Text("No Xcode accounts found. Sign in to Xcode with an Apple ID to see its teams here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("accounts.xcode.empty")
            } else {
                ForEach(accounts) { account in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(account.teams) { team in
                            HStack(spacing: 8) {
                                Text(team.name)
                                    .font(.callout)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(team.id)
                                    .font(.callout.monospaced())
                                    .foregroundStyle(.secondary)
                                if let role = team.role {
                                    Text(role)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if account.teams.isEmpty {
                            Text("No teams for this account.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("accounts.xcode.account")
                }
            }

            Button("Manage in Xcode…") {
                openXcodeAccounts()
            }
        } header: {
            Text("Xcode")
        } footer: {
            Text("Quill builds with these accounts when it updates signing, so nothing needs setting up here.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var appStoreConnectSection: some View {
        Section {
            if store.keys.isEmpty {
                Text("No keys yet. Add a key to build with an App Store Connect API key.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("accounts.keys.empty")
            } else {
                ForEach(store.keys) { key in
                    keyRow(key)
                }
            }

            Button("Add Key…") {
                isAddingKey = true
            }
            .accessibilityIdentifier("accounts.keys.add")
        } header: {
            Text("App Store Connect")
        } footer: {
            Text("The private key is kept in the Keychain. Only its name and IDs are stored in Quill's settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func keyRow(_ key: AppStoreConnectKey) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.name)
                    .lineLimit(1)
                Text("\(key.keyID) · issuer \(key.issuerID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if store.defaultKeyID == key.id {
                Text("Default")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Button("Make Default") {
                    store.defaultKeyID = key.id
                }
                .controlSize(.small)
            }
            Button("Edit") {
                editingKey = key
            }
            .controlSize(.small)
            Button("Remove", role: .destructive) {
                store.remove(key)
            }
            .controlSize(.small)
        }
        .accessibilityIdentifier("accounts.key.row")
    }

    private func openXcodeAccounts() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") else {
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
