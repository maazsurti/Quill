import SwiftUI

struct ProjectEditorView: View {
    @Bindable var model: ProjectEditorModel

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            Divider()
            HStack(spacing: 0) {
                browser
                    .frame(width: 210)
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("projectEditor")
    }

    private var tabStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(model.tabs) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectEditor.tabs")
    }

    private func tabButton(_ tab: ProjectEditorModel.Tab) -> some View {
        let isSelected = model.selectedTab == tab
        return Button {
            model.selectedTab = tab
        } label: {
            Text(tab.title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("projectEditor.tab.\(tab.id)")
    }

    private var browser: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    sectionHeader("PROJECT")
                        .padding(.top, 8)
                    browserRow(
                        selection: .project,
                        icon: "shippingbox.fill",
                        tint: .blue,
                        title: model.name.isEmpty ? "Project" : model.name,
                        identifier: "projectEditor.project"
                    )
                    sectionHeader("TARGETS")
                        .padding(.top, 10)
                    if model.visibleTargets.isEmpty {
                        Text(model.isLoading ? "Loading…" : "No targets")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .accessibilityIdentifier("projectEditor.targets.empty")
                    } else {
                        ForEach(model.visibleTargets) { target in
                            browserRow(
                                selection: .target(target.name),
                                icon: target.kind.systemImage,
                                tint: .secondary,
                                title: target.name,
                                identifier: "projectEditor.target.\(target.name)"
                            )
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)

            filterFooter
        }
        .accessibilityIdentifier("projectEditor.browser")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
    }

    private func browserRow(
        selection: ProjectEditorModel.Selection,
        icon: String,
        tint: Color,
        title: String,
        identifier: String
    ) -> some View {
        let isSelected = model.selection == selection
        return Button {
            model.select(selection)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(tint))
                    .frame(width: 15, height: 15)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.accentColor.opacity(0.2))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var filterFooter: some View {
        VStack(spacing: 6) {
            TextField("Filter", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .accessibilityIdentifier("projectEditor.filter")

            HStack(spacing: 8) {
                Button {} label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11))
                }
                .disabled(true)
                .help("Add a target")
                .accessibilityLabel("Add a target")
                .accessibilityIdentifier("projectEditor.addTarget")

                Button {} label: {
                    Image(systemName: "minus")
                        .font(.system(size: 11))
                }
                .disabled(true)
                .help("Remove the selected target")
                .accessibilityLabel("Remove the selected target")
                .accessibilityIdentifier("projectEditor.removeTarget")

                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(8)
    }

    @ViewBuilder
    private var content: some View {
        switch model.selectedTab {
        case .general:
            if let target = model.selectedTarget {
                general(target)
            } else {
                placeholder(.general)
            }
        case .info:
            switch model.selection {
            case .project:
                projectInfo
            case .target:
                placeholder(.info)
            }
        default:
            placeholder(model.selectedTab)
        }
    }

    private func general(_ target: ProjectEditorData.Target) -> some View {
        Form {
            EditorSection("Supported Destinations") {
                destinations(target)
            }

            EditorSection("Minimum Deployments") {
                if target.minimumDeployments.isEmpty {
                    emptyText("No deployment target.")
                } else {
                    ForEach(target.minimumDeployments) { deployment in
                        EditorRow(title: deployment.name, value: deployment.version)
                    }
                }
            }

            EditorSection("Identity") {
                EditorRow(title: "App Category", value: target.appCategory ?? "None")
                EditorRow(title: "Display Name", value: target.displayName)
                EditorRow(title: "Bundle Identifier", value: target.bundleIdentifier ?? "None")
                EditorRow(title: "Version", value: target.version ?? "None")
                EditorRow(title: "Build", value: target.build ?? "None")
            }

            EditorSection("Deployment Info") {
                emptyText("No deployment options.")
            }

            EditorSection("App Icons and Launch Screen") {
                EditorRow(title: "App Icon", value: "None")
                EditorRow(title: "Launch Screen", value: "None")
            }

            EditorSection("Supported Intents") {
                emptyText("No intents.")
            }

            EditorSection("Frameworks, Libraries, and Embedded Content") {
                emptyText("No frameworks.")
            }

            EditorSection("Development Assets") {
                emptyText("No development assets.")
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("projectEditor.content")
    }

    private var projectInfo: some View {
        Form {
            EditorSection("Project") {
                EditorRow(title: "Project Name", value: model.data.name.isEmpty ? model.name : model.data.name)
                EditorRow(title: "Organization Name", value: "None")
                EditorRow(title: "Bundle Identifier", value: model.data.bundleIdentifier ?? "None")
            }

            EditorSection("Localizations") {
                if model.data.localizations.isEmpty {
                    emptyText("No localizations.")
                } else {
                    ForEach(model.data.localizations, id: \.self) { region in
                        EditorRow(
                            title: regionName(region),
                            value: region == model.data.developmentRegion ? "Development Language" : "Localized"
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("projectEditor.content")
    }

    private func placeholder(_ tab: ProjectEditorModel.Tab) -> some View {
        PaneEmptyState(
            title: tab.title,
            systemImage: symbol(for: tab),
            message: "Read-only for now."
        )
        .accessibilityIdentifier("projectEditor.content")
    }

    private func destinations(_ target: ProjectEditorData.Target) -> some View {
        Group {
            if target.destinations.isEmpty {
                emptyText("No supported destinations.")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
                    GridRow {
                        Text("Destination")
                        Text("SDK")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                    Divider()
                        .gridCellColumns(2)

                    ForEach(target.destinations) { destination in
                        GridRow {
                            HStack(spacing: 6) {
                                Image(systemName: destinationSymbol(destination.name))
                                    .foregroundStyle(.secondary)
                                Text(destination.name)
                            }
                            Text(destination.sdk)
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("projectEditor.destinations")
            }
        }
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func regionName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier)?.capitalized ?? identifier
    }

    private func destinationSymbol(_ name: String) -> String {
        switch name {
        case "iPhone": "iphone"
        case "iPad": "ipad"
        case "Mac", "Mac Catalyst": "desktopcomputer"
        case "Apple TV": "appletv"
        case "Apple Watch": "applewatch"
        case "Apple Vision": "visionpro"
        default: "display"
        }
    }

    private func symbol(for tab: ProjectEditorModel.Tab) -> String {
        switch tab {
        case .general: "gearshape"
        case .signingCapabilities: "checkmark.seal"
        case .resourceTags: "tag"
        case .info: "info.circle"
        case .buildSettings: "slider.horizontal.3"
        case .buildPhases: "list.bullet.rectangle"
        case .buildRules: "checklist"
        case .packageDependencies: "shippingbox"
        }
    }
}

private struct EditorSection<Content: View>: View {
    let title: String
    let content: Content

    @State private var isExpanded = true

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .padding(.top, 2)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
    }
}

private struct EditorRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.system(size: 12))
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .combine)
    }
}
