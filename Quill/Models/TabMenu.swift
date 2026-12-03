import AppKit

enum TabMenuAction: String, CaseIterable, Sendable {
    case pin
    case unpin
    case close
    case closeOthers
    case closeToRight
    case closeAll
    case showInFinder
    case showInProjectNavigator
    case openWithExternalEditor
    case copyPath
    case copyRelativePath
    case reopenClosed

    var title: String {
        switch self {
        case .pin: "Pin Tab"
        case .unpin: "Unpin Tab"
        case .close: "Close Tab"
        case .closeOthers: "Close Other Tabs"
        case .closeToRight: "Close Tabs to the Right"
        case .closeAll: "Close All Tabs"
        case .showInFinder: "Show in Finder"
        case .showInProjectNavigator: "Show in Project Navigator"
        case .openWithExternalEditor: "Open with External Editor"
        case .copyPath: "Copy Path"
        case .copyRelativePath: "Copy Relative Path"
        case .reopenClosed: "Reopen Closed Tab"
        }
    }
}

struct TabMenuItem: Hashable, Sendable {
    let action: TabMenuAction
    let isEnabled: Bool
}

struct TabMenu: Equatable, Sendable {
    let items: [TabMenuItem?]

    var actions: [TabMenuAction] {
        items.compactMap { $0?.action }
    }

    func item(_ action: TabMenuAction) -> TabMenuItem? {
        items.compactMap { $0 }.first { $0.action == action }
    }
}
