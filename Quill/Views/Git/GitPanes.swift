import SwiftUI

enum DiffSelection: Hashable {
    case workingTree(path: String)
    case commit(GitCommit)
}

struct GitChangesPane: View {
    let repo: URL
    @Binding var selection: DiffSelection?

    var body: some View {
        ContentUnavailableView("Changes", systemImage: "plusminus")
    }
}

struct GitHistoryPane: View {
    let repo: URL
    @Binding var selection: DiffSelection?

    var body: some View {
        ContentUnavailableView("History", systemImage: "clock")
    }
}

struct DiffDetailView: View {
    let repo: URL
    let selection: DiffSelection

    var body: some View {
        ContentUnavailableView("Diff", systemImage: "doc.text.magnifyingglass")
    }
}
