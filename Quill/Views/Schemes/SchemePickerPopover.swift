import SwiftUI

struct SchemePickerPopover: View {
    @Bindable var controller: WorkspaceController
    @Binding var isPresented: Bool

    var body: some View {
        PickerPopover(
            items: items,
            actions: actions,
            initialSelection: controller.selectedScheme,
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
        schemes.map { scheme in
            PickerPopoverItem(
                id: scheme,
                title: scheme,
                isSelected: scheme == controller.selectedScheme,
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
        isPresented = false
    }
}
