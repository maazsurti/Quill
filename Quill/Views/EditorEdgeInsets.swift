import SwiftUI

struct EditorEdgeInsetsKey: EnvironmentKey {
    static let defaultValue: EdgeInsets = EdgeInsets(top: 1, leading: 0, bottom: 0, trailing: 0)
}

extension EnvironmentValues {
    var editorEdgeInsets: EditorEdgeInsetsKey.Value {
        get { self[EditorEdgeInsetsKey.self] }
        set { self[EditorEdgeInsetsKey.self] = newValue }
    }
}

extension EdgeInsets {
    var nsEdgeInsets: NSEdgeInsets {
        NSEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
    }
}
