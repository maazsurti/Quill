import Foundation

enum SchemeSheet: Identifiable, Hashable {
    case edit(String)
    case new
    case manage

    var id: String {
        switch self {
        case let .edit(scheme): "edit.\(scheme)"
        case .new: "new"
        case .manage: "manage"
        }
    }
}
