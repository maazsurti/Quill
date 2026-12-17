import AppKit
import SwiftUI

struct RunningProcessItem: Identifiable {
    let id: UUID
    let name: String
    let destinationName: String
    let appIcon: NSImage?

    init(id: UUID, name: String, destinationName: String, appIcon: NSImage?) {
        self.id = id
        self.name = name
        self.destinationName = destinationName
        self.appIcon = appIcon
    }

    init(entry: RunningAppsStore.Entry) {
        id = entry.id
        name = entry.scheme.isEmpty ? entry.projectName : entry.scheme
        destinationName = entry.destination.name
        appIcon = MainActor.assumeIsolated {
            entry.owner.schemeAppIcons[entry.scheme]
                ?? entry.owner.selectedScheme.flatMap { entry.owner.schemeAppIcons[$0] }
        }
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

    private var width: CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let text = items.map { ceil(($0.name as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        return min(240, max(112, text + 18 + 6 + 14 + 22))
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(items) { item in
                ProcessRow(item: item, onClose: onClose)
            }
        }
        .padding(5)
        .frame(width: width, alignment: .leading)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.processes.rawValue)
    }
}

private struct ProcessRow: View {
    let item: RunningProcessItem
    let onClose: (RunningProcessItem) -> Void
    @State private var isHovering = false

    var body: some View {
        Button {
            onClose(item)
        } label: {
            HStack(spacing: 6) {
                Group {
                    if let appIcon = item.appIcon {
                        Image(nsImage: appIcon)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Image(systemName: "app.dashed")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(item.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(isHovering ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help("Close \(item.name) on \(item.destinationName)")
        .accessibilityLabel("Close \(item.name) on \(item.destinationName)")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.processRow.rawValue)
    }
}
