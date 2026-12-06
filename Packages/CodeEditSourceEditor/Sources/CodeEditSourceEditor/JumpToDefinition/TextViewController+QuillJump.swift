import AppKit

extension TextViewController {
    public func jumpToDefinition() {
        guard let cursor = cursorPositions.first else { return }
        jumpToDefinitionModel?.performJump(at: cursor.range)
    }

    public func jumpToDefinition(at range: NSRange) {
        jumpToDefinitionModel?.performJump(at: range)
    }
}
