import SwiftUI

struct WelcomeView: View {
    let onNewProject: () -> Void
    let onOpen: (URL) -> Void

    @State private var recents = RecentProjects.shared

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Quill")
                .font(.largeTitle)
                .padding(.top, 8)

            VStack(spacing: 8) {
                Button("New Project…", action: onNewProject)
                    .frame(maxWidth: .infinity)
                Button("Open…") {
                    guard let url = ProjectPanel.chooseProject() else { return }
                    onOpen(url)
                }
                .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .frame(maxWidth: 240)
            .padding(.top, 20)

            if !recents.urls.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recent")
                        .font(.headline)
                        .padding(.bottom, 6)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(recents.urls, id: \.self) { url in
                                RecentProjectRow(url: url) {
                                    onOpen(url)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 28)
            }

            Spacer(minLength: 24)
        }
        .frame(width: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowSizer(size: NSSize(width: 720, height: 460)))
    }
}

private struct RecentProjectRow: View {
    let url: URL
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(abbreviatedPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(isHovering ? Color.primary.opacity(0.06) : Color.clear, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(url.path)
    }

    private var abbreviatedPath: String {
        let path = url.path
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
