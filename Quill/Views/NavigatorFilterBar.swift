import SwiftUI

struct NavigatorFilterBar: View {
    static let topPadding: CGFloat = 4
    static let fieldHeight: CGFloat = 28
    static let bottomPadding: CGFloat = 8
    static let totalHeight: CGFloat = topPadding + fieldHeight + bottomPadding

    @Binding var text: String
    var recents: Binding<[String]>?
    var placeholder = "Filter"
    var leadingSymbol = "magnifyingglass"
    var identifierPrefix = "navigator.filter"
    var recentOnly: Binding<Bool>?
    var showsErrorsOnly: Binding<Bool>?
    var onAddFile: (() -> Void)?
    var onAddFolder: (() -> Void)?

    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @FocusState private var isFocused: Bool
    @State private var showsRecents = false

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var emphasized: Bool { isFocused || !text.isEmpty }
    private var iconSize: CGFloat { navigatorSize.fontSize }

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                if onAddFile != nil || onAddFolder != nil {
                    addMenu
                }

                HStack(spacing: 4) {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: iconSize, weight: .regular))
                        .frame(width: 18, height: 18)
                        .foregroundStyle(emphasized ? Color.primary : Color.secondary)

                    TextField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: navigatorSize.fontSize))
                        .focused($isFocused)
                        .onSubmit { remember() }
                        .onExitCommand { clear() }
                        .accessibilityIdentifier("\(identifierPrefix).field")

                    if !text.isEmpty {
                        Button {
                            clear()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: iconSize))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear filter")
                        .accessibilityLabel("Clear filter")
                        .accessibilityIdentifier("\(identifierPrefix).clear")
                    }

                    recentButton

                    if let showsErrorsOnly {
                        Button {
                            showsErrorsOnly.wrappedValue.toggle()
                        } label: {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: iconSize, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(showsErrorsOnly.wrappedValue ? Color.accentColor : Color.secondary)
                        .help("Show errors only")
                        .accessibilityLabel("Show errors only")
                        .accessibilityAddTraits(showsErrorsOnly.wrappedValue ? .isSelected : [])
                        .accessibilityIdentifier("\(identifierPrefix).errors")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: Self.fieldHeight)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onTapGesture { isFocused = true }
                .accessibilityIdentifier("\(identifierPrefix).bar")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, Self.topPadding)
        .padding(.bottom, Self.bottomPadding)
        .contentShape(FilterBarHitShape(showsAddMenu: onAddFile != nil || onAddFolder != nil))
    }

    @ViewBuilder
    private var recentButton: some View {
        if let recentOnly {
            Button {
                recentOnly.wrappedValue.toggle()
            } label: {
                Image(systemName: "clock")
                    .font(.system(size: iconSize))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(recentOnly.wrappedValue ? Color.accentColor : Color.secondary)
            .help("Show recent issues only")
            .accessibilityLabel("Show recent issues only")
            .accessibilityAddTraits(recentOnly.wrappedValue ? .isSelected : [])
            .accessibilityIdentifier("\(identifierPrefix).recent")
        } else {
            Button {
                showsRecents.toggle()
            } label: {
                Image(systemName: "clock")
                    .font(.system(size: iconSize))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Recent filters")
            .accessibilityLabel("Recent filters")
            .accessibilityIdentifier("\(identifierPrefix).recent")
            .popover(isPresented: $showsRecents, arrowEdge: .bottom) {
                recentsMenu
            }
        }
    }

    private var addMenu: some View {
        Menu {
            if let onAddFile {
                Button("New File\u{2026}", action: onAddFile)
            }
            if let onAddFolder {
                Button("New Folder\u{2026}", action: onAddFolder)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: iconSize, weight: .medium))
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
            if recents?.wrappedValue.isEmpty != false {
                Text("No Recent Filters")
                    .font(.system(size: navigatorSize.headerFontSize))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else if let recents {
                ForEach(recents.wrappedValue, id: \.self) { recent in
                    Button {
                        text = recent
                        showsRecents = false
                        isFocused = true
                    } label: {
                        Text(recent)
                            .font(.system(size: navigatorSize.headerFontSize))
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
        guard let recents else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        recents.wrappedValue.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        recents.wrappedValue.insert(value, at: 0)
        if recents.wrappedValue.count > 5 {
            recents.wrappedValue.removeLast(recents.wrappedValue.count - 5)
        }
    }
}

private struct FilterBarHitShape: Shape {
    var showsAddMenu: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let pillLeading: CGFloat = showsAddMenu ? rect.minX + 42 : rect.minX + 8
        let pill = CGRect(x: pillLeading, y: rect.minY + NavigatorFilterBar.topPadding, width: rect.maxX - 8 - pillLeading, height: NavigatorFilterBar.fieldHeight)
        path.addPath(Path(roundedRect: pill, cornerRadius: 14))
        if showsAddMenu {
            path.addPath(Path(ellipseIn: CGRect(x: rect.minX + 8, y: rect.minY + NavigatorFilterBar.topPadding, width: 28, height: NavigatorFilterBar.fieldHeight)))
        }
        return path
    }
}
