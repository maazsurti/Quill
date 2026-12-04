//
//  VisibleRangeProvider.swift
//  CodeEditSourceEditor
//
//  Created by Khan Winter on 10/13/24.
//

import AppKit
import CodeEditTextView

@MainActor
protocol VisibleRangeProviderDelegate: AnyObject {
    func visibleSetDidUpdate(_ newIndices: IndexSet)
}

/// Provides information to ``HighlightProviderState``s about what text is visible in the editor. Keeps it's contents
/// in sync with a text view and notifies listeners about changes so highlights can be applied to newly visible indices.
@MainActor
class VisibleRangeProvider {
    private weak var textView: TextView?
    private weak var minimapView: MinimapView?
    weak var delegate: VisibleRangeProviderDelegate?

    private func validRange(_ range: NSRange?) -> NSRange? {
        guard let range, range.location != NSNotFound, range.length != NSNotFound,
              range.location >= 0, range.length >= 0,
              let length = textView?.length, range.max <= length else { return nil }
        return range
    }

    var documentRange: NSRange {
        validRange(textView?.documentRange) ?? .zero
    }

    /// The set of visible indexes in the text view
    lazy var visibleSet: IndexSet = {
        return IndexSet(integersIn: validRange(textView?.visibleTextRange) ?? .zero)
    }()

    init(textView: TextView, minimapView: MinimapView?) {
        self.textView = textView
        self.minimapView = minimapView

        if let scrollView = textView.enclosingScrollView {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(visibleTextChanged),
                name: NSView.frameDidChangeNotification,
                object: scrollView
            )

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(visibleTextChanged),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleTextChanged),
            name: NSView.frameDidChangeNotification,
            object: textView
        )
    }

    /// Updates the view to highlight newly visible text when the textview is scrolled or bounds change.
    @objc func visibleTextChanged() {
        guard let textViewVisibleRange = validRange(textView?.visibleTextRange) else {
            return
        }
        var visibleSet = IndexSet(integersIn: textViewVisibleRange)
        if !(minimapView?.isHidden ?? true), let minimapVisibleRange = validRange(minimapView?.visibleTextRange) {
            visibleSet.formUnion(IndexSet(integersIn: minimapVisibleRange))
        }
        self.visibleSet = visibleSet
        delegate?.visibleSetDidUpdate(visibleSet)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
