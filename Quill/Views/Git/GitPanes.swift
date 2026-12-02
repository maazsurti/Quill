import SwiftUI

struct GitChangesPane: View {
    let repo: URL

    var body: some View {
        ContentUnavailableView("Changes", systemImage: "plusminus")
    }
}

struct GitHistoryPane: View {
    let repo: URL

    var body: some View {
        ContentUnavailableView("History", systemImage: "clock")
    }
}
