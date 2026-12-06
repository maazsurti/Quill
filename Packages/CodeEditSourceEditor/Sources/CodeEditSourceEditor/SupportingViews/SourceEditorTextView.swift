//
//  SourceEditorTextView.swift
//  CodeEditSourceEditor
//
//  Created by Khan Winter on 7/23/25.
//

import AppKit
import CodeEditTextView

@MainActor
public protocol EditorContextMenuDelegate: AnyObject {
    func contextMenuItems(for event: NSEvent) -> [NSMenuItem]
}

final class SourceEditorTextView: TextView {
    var additionalCursorRects: [(NSRect, NSCursor)] = []
    weak var contextMenuDelegate: EditorContextMenuDelegate?

    override public func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        guard let items = contextMenuDelegate?.contextMenuItems(for: event), !items.isEmpty else {
            return menu
        }
        for item in items.reversed() {
            menu.insertItem(item, at: 0)
        }
        menu.insertItem(.separator(), at: items.count)
        return menu
    }

    override func resetCursorRects() {
        discardCursorRects()
        super.resetCursorRects()
        additionalCursorRects.forEach { (rect, cursor) in
            addCursorRect(rect, cursor: cursor)
        }
    }
}
