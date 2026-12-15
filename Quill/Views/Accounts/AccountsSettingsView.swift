import AppKit
import SwiftUI

struct AccountsSettingsView: View {
    @State private var store = AppStoreConnectKeyStore.shared
    @State private var editingKey: AppStoreConnectKey?
    @State private var isAddingKey = false
    @State private var accounts: [XcodeAccount] = []
    @State private var loadedAccounts = false
    @State private var keyToRemove: AppStoreConnectKey?
    @State private var xcodeMessage: String?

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
        .confirmationDialog(
            removeTitle,
            isPresented: Binding(
                get: { keyToRemove != nil },
                set: { if !$0 { keyToRemove = nil } }
            ),
            presenting: keyToRemove
        ) { key in
            Button("Remove", role: .destructive) {
                keyToRemove = nil
                store.remove(key)
            }
            Button("Cancel", role: .cancel) {}
        } message: { key in
            Text("The key \u{201C}\(key.name)\u{201D} and its private key are removed from Quill.")
        }
        .alert(
            "Couldn't Open Xcode",
            isPresented: Binding(
                get: { xcodeMessage != nil },
                set: { if !$0 { xcodeMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(xcodeMessage ?? "")
        }
    }

    private var removeTitle: String {
        "Remove \u{201C}" + (keyToRemove?.name ?? "") + "\u{201D}?"
    }

    private var allTeams: [XcodeTeam] {
        accounts.flatMap(\.teams)
    }

    private var xcodeSection: some View {
        Section {
            if loadedAccounts == false {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading accounts…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("accounts.xcode.loading")
            } else if allTeams.isEmpty {
                Text("No Xcode accounts found. Sign in to Xcode with an Apple ID to see its teams here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("accounts.xcode.empty")
            } else {
                ForEach(allTeams) { team in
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
                    .accessibilityIdentifier("accounts.xcode.team")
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
                keyToRemove = key
            }
            .controlSize(.small)
        }
        .accessibilityIdentifier("accounts.key.row")
    }

    private func openXcodeAccounts() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") else {
            xcodeMessage = "Xcode isn't installed on this Mac."
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } catch {
                xcodeMessage = error.localizedDescription
            }
        }
    }
}
