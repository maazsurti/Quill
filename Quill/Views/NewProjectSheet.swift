import SwiftUI

struct NewProjectSheet: View {
    let onCreate: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var organizationIdentifier: String
    @State private var location: URL
    @State private var errorMessage: String?
    @State private var isCreating = false

    private static let organizationKey = "Quill.organizationIdentifier"
    private static let locationKey = "Quill.newProjectLocation"

    init(onCreate: @escaping (URL) -> Void) {
        self.onCreate = onCreate
        let defaults = UserDefaults.standard
        _organizationIdentifier = State(
            initialValue: defaults.string(forKey: Self.organizationKey) ?? "com.example"
        )
        if let stored = defaults.string(forKey: Self.locationKey), !stored.isEmpty {
            _location = State(initialValue: URL(fileURLWithPath: stored, isDirectory: true))
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
            _location = State(initialValue: documents.appendingPathComponent("Work/Projects", isDirectory: true))
        }
    }

    private var isNameValid: Bool {
        NewProjectService.isValidName(name)
    }

    private var isOrganizationValid: Bool {
        let trimmed = organizationIdentifier.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private var canCreate: Bool {
        isNameValid && isOrganizationValid && !isCreating
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Project")
                .font(.title2)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Product Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                    if !name.isEmpty && !isNameValid {
                        Text("Use letters, numbers and underscores, starting with a letter.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Organization Identifier", text: $organizationIdentifier)
                        .textFieldStyle(.roundedBorder)
                    if !organizationIdentifier.isEmpty && !isOrganizationValid {
                        Text("Use letters, numbers, dots, dashes and underscores.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Location")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(location.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(location.path)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 6)
                            .background(.quaternary, in: .rect(cornerRadius: 5))
                        Button("Choose…") {
                            if let url = ProjectPanel.chooseDirectory(startingAt: location) {
                                location = url
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(errorMessage)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(20)
        .frame(width: 440)
        .frame(minHeight: 320)
    }

    private func create() {
        isCreating = true
        errorMessage = nil
        do {
            let url = try NewProjectService().create(
                name: name,
                organizationIdentifier: organizationIdentifier,
                in: location
            )
            UserDefaults.standard.set(organizationIdentifier, forKey: Self.organizationKey)
            UserDefaults.standard.set(location.path, forKey: Self.locationKey)
            onCreate(url)
        } catch {
            errorMessage = statusLine(from: error.localizedDescription)
        }
        isCreating = false
    }
}
