import Probing
import SwiftUI

enum FinderMetrics {
    static let collapsedPanelWidth: CGFloat = 467
    static let expandedPanelWidth: CGFloat = 640
    static let containerSpacing: CGFloat = 8
    static let panelRadius: CGFloat = 20
    static let capsulePadding: CGFloat = 8
    static let searchContentHeight: CGFloat = 24
    static let searchFontSize: CGFloat = 16
    static let searchSpacing: CGFloat = 8
    static let listInset: CGFloat = 8
    static let listVerticalInset: CGFloat = 8
    static let dividerHeight: CGFloat = 1
    static let rowSpacing: CGFloat = 0
    static let rowHeight: CGFloat = 56
    static let rowHorizontalPadding: CGFloat = 12
    static let iconSize: CGFloat = 32
    static let iconGlyphSize: CGFloat = 15
    static let tileRadius: CGFloat = 8
    static let iconSpacing: CGFloat = 12
    static let emptyContentHeight: CGFloat = 110
    static let indexingContentHeight: CGFloat = 44
    static let nameSize: CGFloat = 15
    static let pathSize: CGFloat = 12
    static let textSpacing: CGFloat = 2
}

struct FileFinderView: View {
    @Bindable var controller: WorkspaceController
    @Bindable var finder: FileFinderModel
    let maxHeight: CGFloat
    let availableWidth: CGFloat
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    private var isExpanded: Bool {
        !finder.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchRowHeight: CGFloat {
        chrome.height(FinderMetrics.searchContentHeight) + chrome.scaled(FinderMetrics.capsulePadding) * 2
    }

    private var capsuleRadius: CGFloat {
        searchRowHeight / 2
    }

    private var maximumListHeight: CGFloat {
        max(0, maxHeight - searchRowHeight - FinderMetrics.dividerHeight)
    }

    private var resultsContentHeight: CGFloat {
        let count = finder.results.count
        guard count > 0 else { return 0 }
        let rowsHeight = CGFloat(count) * chrome.height(FinderMetrics.rowHeight)
        let spacingHeight = CGFloat(count - 1) * chrome.scaled(FinderMetrics.rowSpacing)
        let insetsHeight = chrome.scaled(FinderMetrics.listVerticalInset) * 2
        return insetsHeight + rowsHeight + spacingHeight
    }

    private var resultsListHeight: CGFloat {
        min(resultsContentHeight, maximumListHeight)
    }

    private var panelWidth: CGFloat {
        let targetWidth = chrome.scaled(isExpanded ? FinderMetrics.expandedPanelWidth : FinderMetrics.collapsedPanelWidth)
        return min(targetWidth, availableWidth)
    }

    private var panelShape: UnevenRoundedRectangle {
        let expandedRadius = chrome.scaled(FinderMetrics.panelRadius)
        let topRadius = isExpanded ? expandedRadius : capsuleRadius
        let bottomRadius = isExpanded ? expandedRadius : capsuleRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )
    }

    private var morphAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.18)
    }

    private var resultsTransition: AnyTransition {
        .opacity
    }

    private var heightAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.18)
    }

    private var emptyStateHeight: CGFloat {
        chrome.height(FinderMetrics.emptyContentHeight) + chrome.scaled(FinderMetrics.listVerticalInset) * 2
    }

    private var expandedHeightKey: CGFloat {
        if finder.isIndexing {
            return chrome.height(FinderMetrics.indexingContentHeight) + chrome.scaled(FinderMetrics.listVerticalInset) * 2
        }
        if finder.isScopeEmpty || finder.results.isEmpty {
            return emptyStateHeight
        }
        return resultsListHeight
    }

    var body: some View {
        GlassEffectContainer(spacing: chrome.scaled(FinderMetrics.containerSpacing)) {
            VStack(spacing: 0) {
                HStack(spacing: chrome.scaled(FinderMetrics.searchSpacing)) {
                    Image(systemName: "magnifyingglass")
                        .font(chrome.font(FinderMetrics.searchFontSize))
                        .foregroundStyle(.secondary)

                    FinderSearchField(
                        text: $finder.query,
                        chrome: chrome,
                        focusRequest: controller.finderFocusRequest,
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
                    .font(chrome.font(FinderMetrics.searchFontSize))
                    .frame(height: chrome.height(FinderMetrics.searchContentHeight))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("finder.scope")
                    .onChange(of: finder.scope) { _, scope in
                        controller.finderFilterScope = scope
                    }
                }
                .padding(chrome.scaled(FinderMetrics.capsulePadding))

                if isExpanded {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(height: FinderMetrics.dividerHeight)
                        .padding(.horizontal, chrome.scaled(FinderMetrics.capsulePadding))
                        .accessibilityHidden(true)
                        .transition(resultsTransition)

                    expandedContent
                        .clipped()
                        .transition(resultsTransition)
                }
            }
            .frame(width: panelWidth)
            .animation(morphAnimation, value: isExpanded)
            .animation(heightAnimation, value: expandedHeightKey)
            .onChange(of: resultsListHeight) { oldValue, newValue in
                Probe.debug("finder", "displayed height changed", fields: [
                    ProbeField("oldHeight", Int(oldValue.rounded())),
                    ProbeField("newHeight", Int(newValue.rounded())),
                    ProbeField("resultCount", finder.results.count),
                ])
            }
            .glassEffect(.regular, in: panelShape)
        }
        .onExitCommand {
            controller.dismissFinder()
        }
    }

    @ViewBuilder
    private var expandedContent: some View {
        if finder.isIndexing {
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Indexing Files\u{2026}")
                    .font(chrome.font(FinderMetrics.nameSize))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, chrome.scaled(FinderMetrics.listVerticalInset))
            .accessibilityIdentifier("finder.indexing")
        } else if finder.isScopeEmpty {
            PaneEmptyState(
                title: finder.scope.emptyTitle,
                systemImage: finder.scope.emptyIcon,
                message: finder.scope.emptyMessage
            )
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, chrome.scaled(FinderMetrics.listVerticalInset))
        } else if finder.results.isEmpty {
            PaneEmptyState(
                title: "No Matching Files",
                systemImage: "doc.text.magnifyingglass",
                message: "Try a different name."
            )
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, chrome.scaled(FinderMetrics.listVerticalInset))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: chrome.scaled(FinderMetrics.rowSpacing)) {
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
                    .padding(.horizontal, chrome.scaled(FinderMetrics.listInset))
                    .padding(.vertical, chrome.scaled(FinderMetrics.listVerticalInset))
                    .transaction { $0.animation = nil }
                }
                .scrollEdgeEffectStyle(.automatic, for: .top)
                .frame(height: resultsListHeight)
                .onChange(of: finder.selection) {
                    guard finder.results.indices.contains(finder.selection) else { return }
                    proxy.scrollTo(finder.results[finder.selection].id)
                }
            }
            .accessibilityIdentifier("finder.results")
        }
    }
}

private struct FinderRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let result: FinderResult
    let isSelected: Bool

    private var iconSpec: FileIconSpec {
        FileIcon.spec(for: result.file.url, isDirectory: false)
    }

    var body: some View {
        HStack(spacing: chrome.scaled(FinderMetrics.iconSpacing)) {
            ZStack {
                RoundedRectangle(cornerRadius: chrome.scaled(FinderMetrics.tileRadius), style: .continuous)
                    .fill(iconSpec.tone.color)

                Image(systemName: iconSpec.symbol)
                    .font(chrome.font(FinderMetrics.iconGlyphSize))
                    .foregroundStyle(.white)
            }
            .frame(width: chrome.scaled(FinderMetrics.iconSize), height: chrome.scaled(FinderMetrics.iconSize))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: chrome.scaled(FinderMetrics.textSpacing)) {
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
        .padding(.horizontal, chrome.scaled(FinderMetrics.rowHorizontalPadding))
        .frame(height: chrome.height(FinderMetrics.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: max(0, chrome.scaled(FinderMetrics.panelRadius) - chrome.scaled(FinderMetrics.listInset)), style: .continuous)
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
    let focusRequest: Int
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
        field.font = .systemFont(ofSize: FinderMetrics.searchFontSize * chrome.scale)
        field.placeholderString = "Find a file by name"
        field.cell?.usesSingleLineMode = true
        field.cell?.truncatesLastVisibleLine = true
        context.coordinator.focus(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            context.coordinator.focus(field)
        }
        let fontSize = FinderMetrics.searchFontSize * chrome.scale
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
        var focusRequest: Int

        init(_ parent: FinderSearchField) {
            self.parent = parent
            self.focusRequest = parent.focusRequest
        }

        func focus(_ field: NSTextField) {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            Probe.debug("finder", "text did change", fields: [ProbeField("queryLength", field.stringValue.count)])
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
