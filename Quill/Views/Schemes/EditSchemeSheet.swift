import SwiftUI

struct EditSchemeSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Bindable var controller: WorkspaceController
    let schemeName: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SchemeDraft.placeholder
    @State private var pane: SchemeEditPane = .build
    @State private var isLoaded = false
    @State private var loadError: String?
    @State private var message: String?

    @ViewBuilder
    private var paneContent: some View {
        switch pane {
        case .build: SchemeBuildPane(draft: $draft)
        case .run: SchemeRunPane(draft: $draft)
        case .test: SchemeTestPane(draft: $draft)
        case .profile: SchemeProfilePane(draft: $draft)
        case .analyze: SchemeAnalyzePane(draft: $draft)
        case .archive: SchemeArchivePane(draft: $draft)
        }
    }

    @ViewBuilder
    private var loadErrorView: some View {
        if let loadError {
            PaneEmptyState(
                title: "Couldn't Load Scheme",
                systemImage: "exclamationmark.triangle",
                message: loadError
            ) {
                Button("Close") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if loadError != nil {
                loadErrorView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !isLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    SchemeEditSidebar(selection: $pane, draft: draft)

                    Divider()

                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            SchemeIcon(
                                scheme: schemeName,
                                kinds: controller.schemeKinds,
                                appIcon: controller.schemeAppIcons[schemeName],
                                size: 20,
                                usesPackageSymbol: true
                            )
                            Text(schemeName)
                                .font(.headline)
                            if draft.isPackage {
                                Text("Read Only")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        Divider()

                        paneContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Spacer(minLength: 0)
        }
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 8) {
                Button("Duplicate Scheme") { duplicateScheme() }
                    .buttonStyle(.glass)
                    .disabled(draft.isPackage)

                Button("Manage Schemes…") { controller.schemeSheet = .manage }
                    .buttonStyle(.glass)

                Spacer(minLength: 0)

                Toggle("Shared", isOn: Binding(
                    get: { draft.isShared },
                    set: { draft.isShared = $0 }
                ))
                .disabled(draft.isPackage)

                Button("Close") { close() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: chrome.scaled(900), height: chrome.height(560))
        .onAppear { load() }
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
    }

    private func load() {
        guard !isLoaded else { return }
        guard let container = controller.container else {
            loadError = "Could not find the scheme “\(schemeName)”."
            isLoaded = true
            return
        }
        guard let info = SchemeFileService.schemeFiles(
            for: container,
            names: [schemeName],
            kinds: controller.schemeKinds
        ).first else {
            loadError = "Could not find the scheme “\(schemeName)”."
            isLoaded = true
            return
        }
        guard let loadedDraft = SchemeFileService.draft(for: info, in: container) else {
            loadError = "Could not read the scheme “\(schemeName)”."
            isLoaded = true
            return
        }
        draft = loadedDraft
        isLoaded = true
    }

    private func close() {
        guard isLoaded, loadError == nil, let container = controller.container else {
            dismiss()
            return
        }
        if !draft.isPackage {
            let info = SchemeFileService.schemeFiles(
                for: container,
                names: [schemeName],
                kinds: controller.schemeKinds
            ).first
            do {
                _ = try SchemeFileService.write(draft, info: info, in: container)
            } catch {
                message = error.localizedDescription
                return
            }
        }
        Task {
            await controller.reloadSchemes()
            dismiss()
        }
    }

    private func duplicateScheme() {
        guard let container = controller.container,
              let info = SchemeFileService.schemeFiles(
                  for: container,
                  names: [schemeName],
                  kinds: controller.schemeKinds
              ).first else { return }
        do {
            let url = try SchemeFileService.duplicate(info, in: container)
            let name = url.deletingPathExtension().lastPathComponent
            Task {
                await controller.reloadSchemes(selecting: name)
                dismiss()
            }
        } catch {
            message = error.localizedDescription
        }
    }
}