import SwiftUI

struct AcknowledgementsSettingsView: View {
    private let projects = ThirdPartyNotices.projects
    @State private var expanded: Set<String> = []

    var body: some View {
        Form {
            Section {
                if projects.isEmpty {
                    Text("No acknowledgements available.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(projects) { project in
                        ProjectRow(project: project, isExpanded: binding(for: project))
                    }
                }
            } footer: {
                Text("Quill is built with these open-source projects.")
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let project: ThirdPartyProject
    @Binding var isExpanded: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                if let source = project.source {
                    Button {
                        openURL(source)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .buttonStyle(.borderless)
                    .contentShape(Rectangle())
                    .help("View Source")
                    .accessibilityLabel("View source for \(project.name)")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(chrome.font(11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: chrome.scaled(12), height: chrome.scaled(12))
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .help(isExpanded ? "Hide licence" : "Show licence")
                .accessibilityLabel(isExpanded ? "Hide licence for \(project.name)" : "Show licence for \(project.name)")
            }

            if isExpanded {
                Text(project.licenceText)
                    .font(.caption)
                    .monospaced()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var subtitle: String {
        [project.licenceName, project.copyright]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
