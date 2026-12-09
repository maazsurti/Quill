import SwiftUI

struct IssueFilterBar: View {
    @Binding var filter: IssueFilter

    var body: some View {
        NavigatorFilterBar(
            text: $filter.text,
            recents: nil,
            leadingSymbol: "line.3.horizontal.decrease",
            identifierPrefix: "issues.filter",
            recentOnly: $filter.recentOnly,
            showsErrorsOnly: $filter.showsErrors
        )
    }
}
