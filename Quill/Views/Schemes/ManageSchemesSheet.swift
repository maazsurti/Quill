import AppKit
import SwiftUI

struct ManageSchemesSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Bindable var controller: WorkspaceController
    @Environment(\.dismiss) private var dismiss
    @State private var schemes: [SchemeFileInfo] = []
    @State private var selection: String?
    @State private var filter = ""
    @State private var autocreate = true
    @State private var pendingDelete: SchemeFileInfo?
    @State private var message: String?

    private var filtered: [SchemeFileInfo] {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return schemes }
        return schemes.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    private var selected: SchemeFileInfo? {
        schemes.first { $0.name == selection }
    }

    private func moveSelection(by delta: Int) {
        let items = filtered
        guard items.isEmpty == false else { return }
        if let selection, let index = items.firstIndex(where: { $0.name == selection }) {
            let next = max(0, min(items.count - 1, index + delta))
            self.selection = items[next].name
        } else {
            self.selection = (delta >= 0 ? items.first : items.last)?.name
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Autocreate schemes", isOn: $autocreate)
                Spacer(minLength: 12)
                Button("Autocreate Schemes Now") { autocreateNow() }
                    .buttonStyle(.glass)
                    .disabled(controller.container == nil)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Table(filtered, selection: $selection) {
                TableColumn("Show") { scheme in
                    ManageShowCell(scheme: scheme, controller: controller)
                }
                .width(42)

                TableColumn("Scheme") { scheme in
                    ManageNameCell(scheme: scheme, controller: controller, edit: edit)
                }

                TableColumn("Container") { scheme in
                    ManageContainerCell(scheme: scheme)
                }
                .width(chrome.scaled(210))

                TableColumn("Shared") { scheme in
                    ManageSharedCell(scheme: scheme, change: setShared)
                }
                .width(52)
            }
            .tableStyle(.inset)
            .frame(minHeight: chrome.height(260))
            .overlay {
                if filtered.isEmpty {
                    Text(schemes.isEmpty ? "No Schemes" : "No Matches")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: filter) { _, _ in
                if let selection, !filtered.contains(where: { $0.name == selection }) {
                    self.selection = filtered.first?.name
                }
            }
            .background(
                SelectionKeyMonitor(
                    onMove: { delta, _ in moveSelection(by: delta) },
                    onSelectAll: nil
                )
            )

            Spacer(minLength: 0)
        }
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 8) {
                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        Button {
                            controller.schemeSheet = .new
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.roundedRectangle(radius: 5))
                        .help("New Scheme")
                        .accessibilityLabel("New Scheme")

                        Button {
                            if let selected { pendingDelete = selected }
                        } label: {
                            Image(systemName: "minus")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.roundedRectangle(radius: 5))
                        .disabled(selected?.isReadOnly ?? true)
                        .help("Delete Scheme")
                        .accessibilityLabel("Delete Scheme")

                        Menu {
                            Button("Duplicate") { duplicateSelected() }
                                .disabled(selected?.isReadOnly ?? true)
                            Button("Edit…") { editSelected() }
                                .disabled(selected == nil)
                            Button("Show in Finder") { showInFinder() }
                                .disabled(selected == nil)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .disabled(selected == nil)
                        .help("More Actions")
                        .accessibilityLabel("More Actions")
                    }
                }

                TextField("Filter", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: chrome.scaled(150))

                Spacer(minLength: 0)

                Button("Edit…") { editSelected() }
                    .buttonStyle(.glass)
                    .disabled(selected == nil)

                Button("Close") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: chrome.scaled(760), height: chrome.height(420))
        .onAppear { load() }
        .alert(
            "Delete Scheme?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { scheme in
            Button("Delete", role: .destructive) { delete(scheme) }
            Button("Cancel", role: .cancel) {}
        } message: { scheme in
            Text("The scheme “\(scheme.name)” will be moved to the Trash.")
        }
        .alert(
            "Scheme Error",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .onChange(of: autocreate) { _, value in
            guard let container = controller.container else { return }
            do {
                try SchemeFileService.setAutocreate(value, for: container)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func load() {
        guard let container = controller.container else { return }
        let names = controller.schemes + Array(controller.hiddenSchemes)
        let ordered = names + controller.schemes.filter { !names.contains($0) }
        let unique = ordered.reduce(into: [String]()) { result, name in
            if !result.contains(name) { result.append(name) }
        }
        schemes = SchemeFileService.schemeFiles(for: container, names: unique, kinds: controller.schemeKinds)
        if let selection, schemes.contains(where: { $0.name == selection }) == false {
            self.selection = schemes.first?.name
        }
        if selection == nil { selection = schemes.first?.name }
        autocreate = SchemeFileService.autocreateEnabled(for: container)
    }

    private func setShared(_ scheme: SchemeFileInfo, shared: Bool) {
        guard let container = controller.container else { return }
        guard var draft = SchemeFileService.draft(for: scheme, in: container) else {
            message = "Could not read the scheme “\(scheme.name)”."
            return
        }
        draft.isShared = shared
        do {
            _ = try SchemeFileService.write(draft, info: scheme, in: container)
            load()
        } catch {
            message = error.localizedDescription
        }
    }

    private func autocreateNow() {
        guard let container = controller.container else { return }
        do {
            let created = try SchemeFileService.createMissingSchemes(for: container)
            reload(selecting: created.first)
            load()
        } catch {
            message = error.localizedDescription
        }
    }

    private func duplicateSelected() {
        guard let selected, let container = controller.container else { return }
        do {
            let url = try SchemeFileService.duplicate(selected, in: container)
            reload(selecting: url.deletingPathExtension().lastPathComponent)
            load()
        } catch {
            message = error.localizedDescription
        }
    }

    private func delete(_ scheme: SchemeFileInfo) {
        do {
            try SchemeFileService.delete(scheme)
            reload()
            load()
        } catch {
            message = error.localizedDescription
        }
    }

    private func edit(_ scheme: SchemeFileInfo) {
        selection = scheme.name
        controller.schemeSheet = .edit(scheme.name)
    }

    private func editSelected() {
        guard let selected else { return }
        edit(selected)
    }

    private func showInFinder() {
        guard let selected else { return }
        SchemeFileService.revealInFinder(selected)
    }

    private func reload(selecting scheme: String? = nil) {
        Task { @MainActor in
            await controller.reloadSchemes(selecting: scheme)
            load()
        }
    }
}

private struct ManageShowCell: View {
    let scheme: SchemeFileInfo
    let controller: WorkspaceController

    var body: some View {
        Toggle("", isOn: Binding(
            get: { !controller.hiddenSchemes.contains(scheme.name) },
            set: { controller.setSchemeShown(scheme.name, shown: $0) }
        ))
        .labelsHidden()
        .disabled(scheme.isReadOnly)
    }
}

private struct ManageNameCell: View {
    let scheme: SchemeFileInfo
    let controller: WorkspaceController
    let edit: (SchemeFileInfo) -> Void

    var body: some View {
        HStack(spacing: 6) {
            SchemeIcon(
                scheme: scheme.name,
                kinds: controller.schemeKinds,
                appIcon: controller.schemeAppIcons[scheme.name],
                usesPackageSymbol: true
            )
            Text(scheme.name)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { edit(scheme) }
    }
}

private struct ManageContainerCell: View {
    let scheme: SchemeFileInfo

    var body: some View {
        HStack(spacing: 4) {
            if scheme.isPackage {
                Image(systemName: "swift")
                    .foregroundStyle(.secondary)
            } else if let image = XcodeIconProvider.projectImage() {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: "app.dashed")
                    .foregroundStyle(.secondary)
            }
            Picker("", selection: .constant(0)) {
                Text(scheme.containerName).tag(0)
            }
            .pickerStyle(.menu)
            .disabled(true)
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

private struct ManageSharedCell: View {
    let scheme: SchemeFileInfo
    let change: (SchemeFileInfo, Bool) -> Void

    var body: some View {
        Toggle("", isOn: Binding(
            get: { scheme.isShared },
            set: { change(scheme, $0) }
        ))
        .labelsHidden()
        .disabled(scheme.isReadOnly)
    }
}
