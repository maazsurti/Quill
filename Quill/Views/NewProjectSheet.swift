import AppKit
import SwiftUI

struct NewProjectSheet: View {
    let onCreate: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var step = 1
    @State private var platform: NewProjectPlatform = .iOS
    @State private var template: NewProjectTemplateKind = .app
    @State private var name = ""
    @State private var organizationIdentifier: String
    @State private var team: SigningTeam?
    @State private var teams: [SigningTeam] = []
    @State private var deviceFamily: DeviceFamily = .universal
    @State private var testing: TestingSystem = .none
    @State private var storage: StorageStyle = .none
    @State private var location: URL
    @State private var createGitRepository = false
    @State private var nameEdited = false
    @State private var organizationEdited = false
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

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .frame(width: 700, height: 560)
        .task { await loadTeams() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
            Spacer(minLength: 0)
            Text("Step \(step) of 3")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var title: String {
        switch step {
        case 1: "Choose a template"
        case 2: "Choose options"
        default: "Choose a location"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 1:
            templateStep
        case 2:
            optionsStep
        default:
            locationStep
        }
    }

    private var templateStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Platform", selection: $platform) {
                ForEach(NewProjectPlatform.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(NewProjectTemplateKind.available(on: platform)) { item in
                        TemplateTile(
                            template: item,
                            platform: platform,
                            isSelected: template == item,
                            select: { template = item },
                            open: {
                                template = item
                                step = 2
                            }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)

            Text("Double-click a template, or select one and click Next.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .onChange(of: platform) { _, value in
            let available = NewProjectTemplateKind.available(on: value)
            if !available.contains(template) {
                template = available.first ?? .app
            }
            deviceFamily = .universal
        }
    }

    private var optionsStep: some View {
        Form {
            Section {
                LabeledContent("Product Name") {
                    TextField("Product Name", text: $name)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .onChange(of: name) { _, _ in nameEdited = true }
                }
                if nameEdited, let message = nameError {
                    inlineError(message)
                }
            } footer: {
                Text(template == .package ? "The package and its library target use this name." : "Names the app and its source folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if template != .package {
                Section {
                    LabeledContent("Team") {
                        Picker("Team", selection: $team) {
                            Text("None").tag(SigningTeam?.none)
                            ForEach(teams) { item in
                                Text(item.displayName).tag(SigningTeam?.some(item))
                            }
                        }
                        .labelsHidden()
                    }

                    LabeledContent("Organization Identifier") {
                        TextField("Organization Identifier", text: $organizationIdentifier)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .onChange(of: organizationIdentifier) { _, _ in organizationEdited = true }
                    }

                    LabeledContent("Bundle Identifier") {
                        Text(bundleIdentifierPreview)
                            .font(.body.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    LabeledContent("Interface", value: "SwiftUI")
                } footer: {
                    if organizationEdited, let message = organizationError {
                        inlineError(message)
                    } else {
                        Text("The bundle identifier is the organization identifier followed by the product name.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if template != .package {
                Section {
                    LabeledContent("Testing System") {
                        Picker("Testing System", selection: $testing) {
                            ForEach(TestingSystem.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                    }
                } footer: {
                    Text(testingFooter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if template.supportsStorage {
                Section {
                    LabeledContent("Storage") {
                        Picker("Storage", selection: $storage) {
                            ForEach(StorageStyle.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("SwiftData adds an Item model and a data store to the app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if platform == .iOS && template == .app {
                Section {
                    LabeledContent("Devices") {
                        Picker("Devices", selection: $deviceFamily) {
                            ForEach(DeviceFamily.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("iPad apps run on iPhone too unless you choose iPad only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .defaultScrollAnchor(.top)
    }

    private var locationStep: some View {
        Form {
            Section {
                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text(location.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(location.path)
                            .foregroundStyle(.secondary)
                        Button("Choose…") {
                            if let url = ProjectPanel.chooseDirectory(startingAt: location) {
                                location = url
                            }
                        }
                    }
                }
                if let destinationError {
                    inlineError(destinationError)
                } else if let nameError {
                    inlineError(nameError)
                }
            } footer: {
                Text("The project is saved in a new folder named \(displayName).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Create Git repository on my Mac", isOn: $createGitRepository)
            } footer: {
                Text("Starts a repository in the project folder and commits the new files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Section {
                    inlineError(errorMessage)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: location) { _, url in
            UserDefaults.standard.set(url.path, forKey: Self.locationKey)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if step > 1 {
                Button("Back") {
                    errorMessage = nil
                    step -= 1
                }
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(step == 3 ? "Create" : "Next") {
                advance()
            }
            .buttonStyle(.glassProminent)
            .tint(.accentColor)
            .keyboardShortcut(.defaultAction)
            .disabled(isCreating || !canAdvance)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
    }

    private var displayName: String {
        NewProjectService.isValidName(name) ? name : "the project"
    }

    private var bundleIdentifierPreview: String {
        let organization = organizationIdentifier.trimmingCharacters(in: .whitespaces)
        let project = NewProjectService.isValidName(name) ? name : "ProductName"
        return "\(organization.isEmpty ? "com.yourcompany" : organization).\(project)"
    }

    private var nameError: String? {
        guard !name.isEmpty else { return "Enter a name for the project." }
        return NewProjectService.isValidName(name)
            ? nil
            : "Use letters and numbers, start with a letter, and skip spaces."
    }

    private var organizationError: String? {
        guard !organizationIdentifier.isEmpty else { return "Enter an organization identifier." }
        return NewProjectService.isValidOrganization(organizationIdentifier)
            ? nil
            : "Use letters, numbers, dots and dashes, and start with a letter."
    }

    private var destinationError: String? {
        guard FileManager.default.fileExists(atPath: location.path) else {
            return "There is no folder at \(location.path). Choose one that exists."
        }
        guard FileManager.default.isWritableFile(atPath: location.path) else {
            return "You don't have permission to write in \(location.path). Choose another folder."
        }
        guard NewProjectService.isValidName(name) else { return nil }
        let root = location.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: root.path) {
            return "A folder named \(name) is already there. Choose another name or location."
        }
        return nil
    }

    private var testingFooter: String {
        switch template {
        case .framework: "Adds a unit test target for the framework."
        case .package: ""
        default: "Adds unit and UI test targets for the app."
        }
    }

    private var canAdvance: Bool {
        switch step {
        case 1:
            return true
        case 2:
            if template == .package {
                return NewProjectService.isValidName(name)
            }
            return NewProjectService.isValidName(name)
                && NewProjectService.isValidOrganization(organizationIdentifier)
        default:
            return NewProjectService.isValidName(name) && destinationError == nil
        }
    }

    private func advance() {
        errorMessage = nil
        guard canAdvance else { return }
        if step < 3 {
            step += 1
            return
        }
        create()
    }

    private func create() {
        isCreating = true
        defer { isCreating = false }
        do {
            let configuration = NewProjectConfiguration(
                platform: platform,
                template: template,
                name: name,
                organizationIdentifier: organizationIdentifier.trimmingCharacters(in: .whitespaces),
                teamIdentifier: team?.identifier,
                deviceFamily: deviceFamily,
                testing: template.supportsTesting ? testing : .none,
                storage: template.supportsStorage ? storage : .none,
                location: location,
                createGitRepository: createGitRepository
            )
            let result = try NewProjectService().create(configuration)
            UserDefaults.standard.set(organizationIdentifier, forKey: Self.organizationKey)
            UserDefaults.standard.set(location.path, forKey: Self.locationKey)
            onCreate(result.projectURL)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadTeams() async {
        let loaded = await Task.detached(priority: .userInitiated) {
            SigningTeams.load()
        }.value
        teams = loaded
    }

    private func inlineError(_ message: String) -> some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(.caption)
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TemplateTile: View {
    let template: NewProjectTemplateKind
    let platform: NewProjectPlatform
    let isSelected: Bool
    let select: () -> Void
    let open: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.quaternary))
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: template.symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    }

                Text(template.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)

                Text(template.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.10)
                    : (isHovering ? Color.primary.opacity(0.07) : Color.primary.opacity(0.04)),
                in: .rect(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
            .contentShape(.rect(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel("\(platform.title) \(template.title)")
    }
}
