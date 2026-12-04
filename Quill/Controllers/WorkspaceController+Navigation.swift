import CoreGraphics
import Foundation

extension WorkspaceController {
    static let historyMenuLimit = 20

    var canGoBack: Bool { navigation.canGoBack }
    var canGoForward: Bool { navigation.canGoForward }

    func goBack() {
        go(.back)
    }

    func goForward() {
        go(.forward)
    }

    func go(_ direction: NavigationDirection) {
        captureEditorState()
        var target: NavigationVisit?
        while let entry = navigation.step(direction) {
            if FileManager.default.fileExists(atPath: entry.url.path) {
                target = entry
                break
            }
            navigation.dropCurrent()
        }
        guard let target else { return }
        restore(target)
    }

    func jump(to entry: NavigationVisit, direction: NavigationDirection) {
        captureEditorState()
        while navigation.current?.url != entry.url, navigation.step(direction) != nil {}
        guard navigation.current?.url == entry.url else { return }
        restore(entry)
    }

    func historyMenuEntries(_ direction: NavigationDirection) -> [NavigationVisit] {
        let entries = direction == .back ? navigation.backEntries : navigation.forwardEntries
        return Array(entries.prefix(Self.historyMenuLimit))
    }

    func historyMenuRows(_ direction: NavigationDirection) -> [NavigationHistoryRow] {
        let entries = historyMenuEntries(direction)
        return entries.enumerated().map { index, entry in
            NavigationHistoryRow(
                id: index,
                entry: entry,
                showsFolder: entries.count { $0.name == entry.name } > 1
            )
        }
    }

    func captureEditorState() {
        guard let snapshot = editorProbe.snapshot() else { return }
        rememberedPositions[snapshot.url] = snapshot
        guard navigation.current?.url == snapshot.url else { return }
        navigation.updateCurrent(url: snapshot.url, selection: snapshot.selection, scroll: snapshot.scroll)
    }

    func recordVisit(for url: URL) {
        let stored = rememberedPositions[url]
        navigation.record(NavigationVisit(url: url, selection: stored?.selection, scroll: stored?.scroll))
    }

    private func restore(_ entry: NavigationVisit) {
        isNavigating = true
        if documents.contains(where: { $0.url == entry.url }) {
            activeDocumentID = entry.url
        } else {
            openDocument(at: entry.url)
        }
        isNavigating = false
        activeDocument?.pendingRestore = OpenDocument.PendingRestore(
            token: UUID(),
            selection: entry.selection,
            scroll: entry.scroll
        )
    }
}
