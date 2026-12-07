import SwiftUI

struct NavigatorFilterBar: View {
    @Binding var text: String
    @Binding var recents: [String]
    var placeholder = "Filter"
    var onAddFile: (() -> Void)?
    var onAddFolder: (() -> Void)?

    @FocusState private var isFocused: Bool
    @State private var showsRecents = false

    private var emphasized: Bool { isFocused || !text.isEmpty }

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                if onAddFile != nil || onAddFolder != nil {
                    addMenu
                }

                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(emphasized ? Color.primary : Color.secondary)

                    TextField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($isFocused)
                        .onSubmit { remember() }
                        .onExitCommand { clear() }
                        .accessibilityIdentifier("navigator.filter.field")

                    if !text.isEmpty {
                        Button {
                            clear()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear filter")
                        .accessibilityLabel("Clear filter")
                        .accessibilityIdentifier("navigator.filter.clear")
                    }

                    Button {
                        showsRecents.toggle()
                    } label: {
                        Image(systemName: "clock")
                            .font(.system(size: 12))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Recent filters")
                    .accessibilityLabel("Recent filters")
                    .accessibilityIdentifier("navigator.filter.recent")
                    .popover(isPresented: $showsRecents, arrowEdge: .bottom) {
                        recentsMenu
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onTapGesture { isFocused = true }
                .accessibilityIdentifier("navigator.filter.bar")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var addMenu: some View {
        Menu {
            if let onAddFile {
                Button("New File…", action: onAddFile)
            }
            if let onAddFolder {
                Button("New Folder…", action: onAddFolder)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.regular.interactive(), in: .circle)
        .help("Add")
        .accessibilityLabel("Add")
        .accessibilityIdentifier("navigator.add")
    }

    private var recentsMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            if recents.isEmpty {
                Text("No Recent Filters")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ForEach(recents, id: \.self) { recent in
                    Button {
                        text = recent
                        showsRecents = false
                        isFocused = true
                    } label: {
                        Text(recent)
                            .font(.system(size: 12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(6)
        .frame(minWidth: 160, alignment: .leading)
    }

    private func clear() {
        if !text.isEmpty {
            remember()
        }
        text = ""
    }

    private func remember() {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        recents.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        recents.insert(value, at: 0)
        if recents.count > 5 {
            recents.removeLast(recents.count - 5)
        }
    }
}
