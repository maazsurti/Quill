import SwiftUI

enum FinderMetrics {
    static let panelPadding: CGFloat = 8
    static let panelRadius: CGFloat = 12
    static let searchHeight: CGFloat = 28
    static let searchInset: CGFloat = listInset + rowHorizontalPadding
    static let listInset: CGFloat = 6
    static let selectionRadius: CGFloat = panelRadius - listInset
    static let listVerticalInset: CGFloat = 4
    static let rowSpacing: CGFloat = 2
    static let rowHeight: CGFloat = 34
    static let rowHorizontalPadding: CGFloat = 8
    static let iconSize: CGFloat = 16
    static let iconSpacing: CGFloat = 7
    static let nameSize: CGFloat = 12
    static let pathSize: CGFloat = 10
    static let textSpacing: CGFloat = 1
}

struct FileFinderView: View {
    @Bindable var controller: WorkspaceController
    @Bindable var finder: FileFinderModel
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(chrome.font(12))
                        .foregroundStyle(.secondary)

                    FinderSearchField(
                        text: $finder.query,
                        chrome: chrome,
                        onMove: { finder.moveSelection(by: $0) },
                        onSubmit: { controller.openFinderSelection() },
                        onCancel: { controller.dismissFinder() }
                    )
                    .accessibilityIdentifier("finder.searchField")

                    Picker("Scope", selection: $finder.scope) {
                        ForEach(FinderFilterScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("finder.scope")
                    .onChange(of: finder.scope) { _, scope in
                        controller.finderFilterScope = scope
                    }
                }
                .padding(.horizontal, FinderMetrics.searchInset)
                .frame(height: chrome.height(FinderMetrics.searchHeight))

                if finder.isIndexing {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Indexing Files\u{2026}")
                            .font(chrome.font(FinderMetrics.nameSize))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("finder.indexing")
                } else if finder.isScopeEmpty {
                    PaneEmptyState(
                        title: finder.scope.emptyTitle,
                        systemImage: finder.scope.emptyIcon,
                        message: finder.scope.emptyMessage
                    )
                } else if finder.results.isEmpty {
                    PaneEmptyState(
                        title: "No Matching Files",
                        systemImage: "doc.text.magnifyingglass",
                        message: "Try a different name."
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: FinderMetrics.rowSpacing) {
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
                            .padding(.horizontal, FinderMetrics.listInset)
                            .padding(.vertical, FinderMetrics.listVerticalInset)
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
            .glassEffect(.regular, in: .rect(cornerRadius: FinderMetrics.panelRadius))
        }
        .padding(FinderMetrics.panelPadding)
        .onExitCommand {
            controller.dismissFinder()
        }
    }
}

private struct FinderRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let result: FinderResult
    let isSelected: Bool

    var body: some View {
        HStack(spacing: FinderMetrics.iconSpacing) {
            FileIconView(spec: FileIcon.spec(for: result.file.url, isDirectory: false), size: 11)
                .frame(width: FinderMetrics.iconSize, height: FinderMetrics.iconSize)

            VStack(alignment: .leading, spacing: FinderMetrics.textSpacing) {
                Text(highlightedName)
                    .font(chrome.font(FinderMetrics.nameSize))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(result.file.relativePath)
                    .font(chrome.font(FinderMetrics.pathSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, FinderMetrics.rowHorizontalPadding)
        .frame(height: chrome.height(FinderMetrics.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: FinderMetrics.selectionRadius, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        }
        .help(result.file.url.path)
        .accessibilityIdentifier("finder.row.\(result.file.relativePath)")
    }

    private var highlightedName: AttributedString {
        let characters = Array(result.file.name)
        var output = AttributedString()
        var cursor = 0
        for index in result.nameIndices where index < characters.count {
            if index > cursor {
                output += AttributedString(String(characters[cursor..<index]))
            }
            var piece = AttributedString(String(characters[index]))
            piece.foregroundColor = .accentColor
            piece.inlinePresentationIntent = .stronglyEmphasized
            output += piece
            cursor = index + 1
        }
        if cursor < characters.count {
            output += AttributedString(String(characters[cursor...]))
        }
        return output
    }
}

private struct FinderSearchField: NSViewRepresentable {
    @Binding var text: String
    let chrome: ChromeText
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
        field.font = .systemFont(ofSize: 13 * chrome.scale)
        field.placeholderString = "Find a file by name"
        field.cell?.usesSingleLineMode = true
        field.cell?.truncatesLastVisibleLine = true
        context.coordinator.focus(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        let fontSize = 13 * chrome.scale
        if field.font?.pointSize != fontSize {
            field.font = .systemFont(ofSize: fontSize)
        }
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
