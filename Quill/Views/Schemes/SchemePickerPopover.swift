import SwiftUI

struct SchemePickerPopover: View {
    @Bindable var controller: WorkspaceController
    @Binding var isPresented: Bool

    var body: some View {
        PickerPopover(
            items: items,
            actions: actions,
            initialSelection: controller.selectedScheme,
            emptyMessage: schemes.isEmpty ? "No Schemes" : "No Matches",
            isPresented: $isPresented
        )
    }

    private var schemes: [String] {
        let visible = controller.schemes.filter { !controller.hiddenSchemes.contains($0) }
        let packages = visible.filter { controller.schemeKinds[$0]?.isPackage == true }
        let project = visible.filter { controller.schemeKinds[$0]?.isPackage != true }
        return project + packages
    }

    private var items: [PickerPopoverItem] {
        let recents = RecentSelections.available(.schemes, in: schemes)
        let section = recents.isEmpty ? nil : "Schemes"
        return recents.map { item(for: $0, id: "recent:\($0)", section: "Recent", isRecent: true) }
            + schemes.map { item(for: $0, id: $0, section: section, isRecent: false) }
    }

    private func item(for scheme: String, id: String, section: String?, isRecent: Bool) -> PickerPopoverItem {
        PickerPopoverItem(
                id: id,
                title: scheme,
                section: section,
                isSelected: !isRecent && scheme == controller.selectedScheme,
                isRecent: isRecent,
                icon: AnyView(
                    SchemeIcon(
                        scheme: scheme,
                        kinds: controller.schemeKinds,
                        appIcon: controller.schemeAppIcons[scheme],
                        usesPackageSymbol: true
                    )
                )
            ) {
                choose(scheme)
            }
    }

    private var actions: [PickerPopoverItem] {
        [
            PickerPopoverItem(id: "action.Edit Scheme…", title: "Edit Scheme…", isAction: true) {
                controller.schemeSheet = .edit(controller.selectedScheme ?? "")
            },
            PickerPopoverItem(id: "action.New Scheme…", title: "New Scheme…", isAction: true) {
                controller.schemeSheet = .new
            },
            PickerPopoverItem(id: "action.Manage Schemes…", title: "Manage Schemes…", isAction: true) {
                controller.schemeSheet = .manage
            }
        ]
    }

    private func choose(_ scheme: String) {
        controller.select(scheme: scheme)
        RecentSelections.record(scheme, as: .schemes)
        isPresented = false
    }
}
