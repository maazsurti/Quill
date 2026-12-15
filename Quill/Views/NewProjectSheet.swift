import AppKit
import SwiftUI

struct NewProjectSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let onCreate: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var step = 1
    @State private var platform: NewProjectPlatform = .iOS
    @State private var template: NewProjectTemplateKind = .app
    @State private var name = ""
    @State private var organizationIdentifier: String
    @State private var team: XcodeTeam?
    @State private var teams: [XcodeTeam] = []
    @State private var deviceFamily: DeviceFamily = .universal
    @State private var interface: NewProjectInterface = .swiftUI
    @State private var testing: TestingSystem = .none
    @State private var storage: StorageStyle = .none
    @State private var location: URL
    @State private var createGitRepository = false
    @State private var nameEdited = false
    @State private var organizationEdited = false
    @State private var errorMessage: String?
    @State private var isCreating = false
    @State private var isLoadingTeams = true

    private static let organizationKey = "Quill.organizationIdentifier"
    private static let locationKey = "Quill.newProjectLocation"

    init(onCreate: @escaping (URL) -> Void, initialStep: Int = 1) {
        self.onCreate = onCreate
        _step = State(initialValue: initialStep)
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
            HStack {
                Text(title)
                    .font(.headline)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer
        }
        .frame(width: chrome.scaled(740), height: chrome.height(500))
        .task { await loadTeams() }
    }

    private var title: String {
        switch step {
        case 1: "Choose a template for your new project:"
        case 2: "Choose options for your new project:"
        default: "Choose where to save your new project:"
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
            CapsuleSegmentedPicker(
                label: "Platform",
                options: NewProjectPlatform.allCases,
                title: \.title,
                identifier: "new-project.platform",
                selection: $platform
            )
            .frame(width: chrome.scaled(700))

            templateGrid
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("new-project.step.template")
        .onChange(of: platform) { _, value in
            let available = NewProjectTemplateKind.available(on: value)
            if !available.contains(template) {
                template = available.first ?? .app
            }
            deviceFamily = .universal
        }
    }

    private var templateGrid: some View {
        let available = NewProjectTemplateKind.available(on: platform)
        return VStack(alignment: .leading, spacing: 12) {
            if available.contains(.app) {
                Text("Application")
                    .font(chrome.font(11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 12) {
                    TemplateTile(
                        template: .app,
                        platform: platform,
                        isSelected: template == .app,
                        select: { template = .app },
                        open: { template = .app; step = 2 }
                    )
                }
            }

            let library = available.filter { $0 != .app }
            if !library.isEmpty {
                Text("Framework & Library")
                    .font(chrome.font(11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 12) {
                    ForEach(library) { item in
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
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: .rect(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var optionsStep: some View {
        Form {
            LabeledContent("Product Name") {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("", text: $name)
                        .multilineTextAlignment(.leading)
                        .frame(width: chrome.scaled(260))
                        .accessibilityIdentifier("new-project.name")
                        .onChange(of: name) { _, _ in nameEdited = true }
                    if nameEdited, let message = nameError {
                        inlineError(message)
                    }
                }
            }

            if template != .package {
                LabeledContent("Team") {
                    if isLoadingTeams {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Loading teams…")
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: chrome.scaled(200), alignment: .leading)
                        .disabled(true)
                    } else {
                        Picker("Team", selection: $team) {
                            Text("None").tag(XcodeTeam?.none)
                            ForEach(teams) { item in
                                Text(item.name).tag(XcodeTeam?.some(item))
                            }
                        }
                        .labelsHidden()
                        .frame(width: chrome.scaled(200), alignment: .leading)
                    }
                }

                LabeledContent("Organization Identifier") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("", text: $organizationIdentifier)
                            .multilineTextAlignment(.leading)
                            .frame(width: chrome.scaled(260))
                            .accessibilityIdentifier("new-project.organization")
                            .onChange(of: organizationIdentifier) { _, _ in organizationEdited = true }
                        if organizationEdited, let message = organizationError {
                            inlineError(message)
                        }
                    }
                }

                LabeledContent("Bundle Identifier") {
                    Text(bundleIdentifierPreview)
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(width: chrome.scaled(260), alignment: .leading)
                }

                LabeledContent("Interface") {
                    if availableInterfaces.count == 1 {
                        Text(NewProjectInterface.swiftUI.title)
                            .frame(width: chrome.scaled(260), alignment: .leading)
                    } else {
                        CapsuleSegmentedPicker(
                            label: "Interface",
                            options: availableInterfaces,
                            title: \.title,
                            identifier: "new-project.interface",
                            selection: $interface
                        )
                        .frame(width: chrome.scaled(260))
                    }
                }

                LabeledContent("Testing System") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Testing System", selection: $testing) {
                            ForEach(TestingSystem.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .fixedSize(horizontal: true, vertical: false)
                        Text(testingFooter)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: chrome.scaled(260), alignment: .leading)
                    }
                }
            }

            if template.supportsStorage {
                LabeledContent("Storage") {
                    CapsuleSegmentedPicker(
                        label: "Storage",
                        options: StorageStyle.allCases,
                        title: \.title,
                        identifier: "new-project.storage",
                        selection: $storage
                    )
                }
            }

            if platform == .iOS && template == .app {
                LabeledContent("Devices") {
                    CapsuleSegmentedPicker(
                        label: "Devices",
                        options: DeviceFamily.allCases,
                        title: \.title,
                        identifier: "new-project.devices",
                        selection: $deviceFamily
                    )
                    .frame(width: chrome.scaled(320))
                }
            }
        }
        .formStyle(.columns)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("new-project.step.options")
        .onChange(of: availableInterfaces) { _, options in
            if !options.contains(interface) { interface = .swiftUI }
        }
    }

    private var locationStep: some View {
        Form {
            LabeledContent("Location:") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(location.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(location.path)
                            .foregroundStyle(.secondary)
                            .frame(width: chrome.scaled(260), alignment: .leading)
                            .accessibilityIdentifier("new-project.location")
                        Button("Choose…") {
                            if let url = ProjectPanel.chooseDirectory(startingAt: location) {
                                location = url
                            }
                        }
                    }
                    if let destinationError {
                        inlineError(destinationError)
                    } else if let nameError {
                        inlineError(nameError)
                    }
                }
            }

            LabeledContent("Source Control:") {
                Toggle("Create Git repository on my Mac", isOn: $createGitRepository)
                    .toggleStyle(.checkbox)
                    .fixedSize()
            }

            if let errorMessage {
                inlineError(errorMessage)
            }
        }
        .formStyle(.columns)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("new-project.step.location")
        .onChange(of: location) { _, url in
            UserDefaults.standard.set(url.path, forKey: Self.locationKey)
        }
    }

    private var footer: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("new-project.cancel")
            Spacer()
            if step > 1 {
                Button("Previous") {
                    errorMessage = nil
                    step -= 1
                }
                .accessibilityIdentifier("new-project.back")
            }
            Button {
                advance()
            } label: {
                if step == 3, isCreating {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Creating…")
                    }
                } else {
                    Text(step == 3 ? "Create" : "Next")
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(isCreating || !canAdvance)
            .accessibilityIdentifier("new-project.advance")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var availableInterfaces: [NewProjectInterface] {
        NewProjectInterface.available(for: platform, template: template)
    }

    private var bundleIdentifierPreview: String {
        let organization = organizationIdentifier.trimmingCharacters(in: .whitespaces)
        guard NewProjectService.isValidName(name),
              NewProjectService.isValidOrganization(organizationIdentifier)
        else { return "—" }
        return "\(organization).\(name)"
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
            if step == 1, !availableInterfaces.contains(interface) { interface = .swiftUI }
            step += 1
            return
        }
        create()
    }

    private func create() {
        guard !isCreating else { return }
        isCreating = true
        let configuration = NewProjectConfiguration(
            platform: platform,
            template: template,
            name: name,
            organizationIdentifier: organizationIdentifier.trimmingCharacters(in: .whitespaces),
            teamIdentifier: team?.id,
            deviceFamily: deviceFamily,
            interface: interface,
            testing: template.supportsTesting ? testing : .none,
            storage: template.supportsStorage ? storage : .none,
            location: location,
            createGitRepository: createGitRepository
        )
        let organization = organizationIdentifier
        let locationPath = location.path
        Task { @MainActor in
            defer { isCreating = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try NewProjectService().create(configuration)
                }.value
                UserDefaults.standard.set(organization, forKey: Self.organizationKey)
                UserDefaults.standard.set(locationPath, forKey: Self.locationKey)
                onCreate(result.projectURL)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadTeams() async {
        teams = await Task.detached(priority: .userInitiated) {
            SigningDataService.accountTeams()
        }.value
        isLoadingTeams = false
    }

    private func inlineError(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("new-project.error")
    }
}

private struct TemplateTile: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let template: NewProjectTemplateKind
    let platform: NewProjectPlatform
    let isSelected: Bool
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                icon
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.accentColor.opacity(0.18))
                        }
                    }
                Text(template.title)
                    .font(chrome.font(12))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background {
                        if isSelected {
                            Capsule().fill(Color.accentColor)
                        }
                    }
                    .frame(width: chrome.scaled(96), alignment: .center)
            }
            .frame(width: chrome.scaled(100))
        }
        .buttonStyle(.plain)
        .frame(width: chrome.scaled(100))
        .contentShape(Rectangle())
        .help(template.summary)
        .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel("\(platform.title) \(template.title)")
        .accessibilityIdentifier("new-project.template.\(template.rawValue)")
    }

    @ViewBuilder
    private var icon: some View {
        if let image = XcodeIconProvider.templateImage(for: template, platform: platform) {
            if image.isTemplate {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.primary)
                    .frame(width: 64, height: 64)
            } else {
                Image(nsImage: image)
                    .renderingMode(.original)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 64, height: 64)
            }
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: 44))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.primary)
                .frame(width: 64, height: 64)
        }
    }

    private var fallbackSymbol: String {
        template.symbol
    }
}
