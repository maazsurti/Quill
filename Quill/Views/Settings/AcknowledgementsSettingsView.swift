import SwiftUI

struct AcknowledgementsSettingsView: View {
    private let projects = ThirdPartyNotices.projects
    @State private var expanded: Set<String> = []

    var body: some View {
        Form {
            Section {
                Text("Quill is built with these open-source projects.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(projects) { project in
                    ProjectRow(project: project, isExpanded: binding(for: project))
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for project: ThirdPartyProject) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(project.name) },
            set: { isOpen in
                if isOpen {
                    expanded.insert(project.name)
                } else {
                    expanded.remove(project.name)
                }
            }
        )
    }
}

private struct ProjectRow: View {
    let project: ThirdPartyProject
    @Binding var isExpanded: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            DisclosureGroup(isExpanded: $isExpanded) {
                Text(project.licenceText)
                    .font(.caption)
                    .monospaced()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }

            if let source = project.source {
                Button {
                    openURL(source)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                }
                .buttonStyle(.borderless)
                .help("View Source")
                .accessibilityLabel("View source for \(project.name)")
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        [project.licenceName, project.copyright]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
