import SwiftUI

struct RunningProcessItem: Identifiable {
    let id: UUID
    let scheme: String
    let projectName: String
    let destinationName: String

    init(id: UUID, scheme: String, projectName: String, destinationName: String) {
        self.id = id
        self.scheme = scheme
        self.projectName = projectName
        self.destinationName = destinationName
    }

    init(entry: RunningAppsStore.Entry) {
        id = entry.id
        scheme = entry.scheme
        projectName = entry.projectName
        destinationName = entry.destination.name
    }
}

struct RunningProcessesPopover: View {
    let items: [RunningProcessItem]
    let onClose: (RunningProcessItem) -> Void

    init(
        items: [RunningProcessItem] = RunningAppsStore.shared.entries.map(RunningProcessItem.init),
        onClose: @escaping (RunningProcessItem) -> Void = { item in
            guard let entry = RunningAppsStore.shared.entries.first(where: { $0.id == item.id }) else { return }
            RunningAppsStore.shared.stop(entry)
        }
    ) {
        self.items = items
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Running Processes")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)
                .padding(.horizontal, 12)

            Divider()

            if items.isEmpty {
                Text("No Running Processes")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 40)
                    .padding(.horizontal, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            row(for: item)
                        }
                    }
                }
                .frame(maxHeight: 240)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(width: 280)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.processes.rawValue)
    }

    private func row(for item: RunningProcessItem) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.green)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.scheme)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(item.projectName) · \(item.destinationName)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)

            Button("Close") {
                onClose(item)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel("Close \(item.scheme) on \(item.destinationName)")
            .accessibilityIdentifier(WorkspaceToolbarIdentifier.processClose.rawValue)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.processRow.rawValue)
    }
}
