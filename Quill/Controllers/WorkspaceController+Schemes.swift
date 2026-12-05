import Foundation

extension WorkspaceController {
    func reloadSchemes(selecting scheme: String? = nil) async {
        guard let container else { return }
        do {
            let listed = try await SchemeService.schemes(for: container)
            let ordered = SchemeOrderService.apply(listed, for: container)
            var visible = ordered.schemes
            if let current = selectedScheme, ordered.hidden.contains(current), !visible.contains(current) {
                visible.append(current)
            }
            if let scheme, !visible.contains(scheme) {
                visible.append(scheme)
            }
            hiddenSchemes = ordered.hidden
            schemes = visible
            if let scheme {
                if let index = hiddenSchemes.firstIndex(of: scheme) {
                    hiddenSchemes.remove(at: index)
                }
                select(scheme: scheme)
            }
            let names = visible + Array(hiddenSchemes)
            let kinds = await SchemeIconService.kinds(for: container, schemeNames: names)
            guard self.container == container else { return }
            schemeKinds = kinds
            persistCache()
            refreshAppIcons()
        } catch {
            status = statusLine(from: error.localizedDescription)
        }
    }

    func setSchemeShown(_ name: String, shown: Bool) {
        guard let container else { return }
        do {
            try SchemeFileService.setShown(name, shown: shown, for: container)
        } catch {
            status = statusLine(from: error.localizedDescription)
            return
        }
        if shown {
            hiddenSchemes.remove(name)
            if !schemes.contains(name) { schemes.append(name) }
        } else {
            hiddenSchemes.insert(name)
        }
    }
}