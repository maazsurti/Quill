import SwiftUI

struct FileFinderView: View {
    @Bindable var controller: WorkspaceController
    @Bindable var finder: FileFinderModel

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    FinderSearchField(
                        text: $finder.query,
                        onMove: { finder.moveSelection(by: $0) },
                        onSubmit: { controller.openFinderSelection() },
                        onCancel: { controller.dismissFinder() }
                    )
                    .accessibilityIdentifier("finder.searchField")
                }
                .padding(.horizontal, 8)
                .frame(height: 28)

                if finder.results.isEmpty {
                    ContentUnavailableView(
                        "No Matching Files",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("Try a different name.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(finder.results.enumerated()), id: \.element.id) { index, result in
                                    FinderRow(result: result, isSelected: index == finder.selection)
                                        .id(result.id)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            finder.selection = index
                                            controller.openFinderSelection()
                                        }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                        }
                        .scrollEdgeEffectStyle(.automatic, for: .top)
                        .onChange(of: finder.selection) {
                            guard finder.results.indices.contains(finder.selection) else { return }
                            proxy.scrollTo(finder.results[finder.selection].id)
                        }
                    }
                    .accessibilityIdentifier("finder.results")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        }
        .padding(8)
        .onExitCommand {
            controller.dismissFinder()
        }
    }
}

private struct FinderRow: View {
    let result: FinderResult
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: result.file.url, isDirectory: false), size: 11)
                .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(highlightedName)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(result.file.relativePath)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background {
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        }
        .help(result.file.url.path)
    }

    private var highlightedName: AttributedString {
        let matches = Set(result.nameIndices)
        var output = AttributedString()
        for (offset, character) in result.file.name.enumerated() {
            var piece = AttributedString(String(character))
            if matches.contains(offset) {
                piece.foregroundColor = .accentColor
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            output += piece
        }
        return output
    }
}

private struct FinderSearchField: NSViewRepresentable {
    @Binding var text: String
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Find a file by name"
        field.cell?.usesSingleLineMode = true
        field.cell?.truncatesLastVisibleLine = true
        context.coordinator.focus(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FinderSearchField

        init(_ parent: FinderSearchField) {
            self.parent = parent
        }

        func focus(_ field: NSTextField) {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMove(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMove(1)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
