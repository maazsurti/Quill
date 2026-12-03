import AppKit

extension TextViewController {
    public var isFindPanelVisible: Bool {
        findViewController?.viewModel.isShowingFindPanel ?? false
    }

    public func dismissFindPanel() {
        findViewController?.hideFindPanel()
    }

    @objc public func performFindPanelAction(_ sender: Any?) {
        let action = (sender as? NSNumber)?.uintValue ?? NSFindPanelAction.showFindPanel.rawValue
        switch action {
        case NSFindPanelAction.showFindPanel.rawValue:
            findViewController?.showFindPanel()
        case NSFindPanelAction.next.rawValue:
            findViewController?.viewModel.moveToNextMatch()
        case NSFindPanelAction.previous.rawValue:
            findViewController?.viewModel.moveToPreviousMatch()
        case 12:
            findViewController?.viewModel.mode = .replace
            findViewController?.showFindPanel()
        default:
            break
        }
    }
}
