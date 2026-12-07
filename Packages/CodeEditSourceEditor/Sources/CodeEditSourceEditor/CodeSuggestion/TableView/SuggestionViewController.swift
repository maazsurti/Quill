//
//  SuggestionViewController.swift
//  CodeEditSourceEditor
//
//  Created by Khan Winter on 7/22/25.
//

import AppKit
import SwiftUI
import Combine

class SuggestionViewController: NSViewController {
    var tintView: NSView = NSView()
    var tableView: NSTableView = NSTableView()
    var scrollView: NSScrollView = NSScrollView()
    var noItemsLabel: NSTextField = NSTextField(labelWithString: "No Completions")
    var previewView: CodeSuggestionPreviewView = CodeSuggestionPreviewView()

    var scrollViewHeightConstraint: NSLayoutConstraint?
    var viewHeightConstraint: NSLayoutConstraint?
    var viewWidthConstraint: NSLayoutConstraint?

    var itemObserver: AnyCancellable?
    var cachedFont: NSFont?

    weak var model: SuggestionViewModel? {
        didSet {
            itemObserver?.cancel()
            itemObserver = model?.$items.receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.onItemsUpdated()
            }
        }
    }

    /// An event monitor for keyboard events
    private var localEventMonitor: Any?
    private var hoverMonitor: Any?
    private var hoveredRow = -1

    weak var windowController: SuggestionController?

    override func loadView() {
        super.loadView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8.5
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        tintView.translatesAutoresizingMaskIntoConstraints = false
        tintView.wantsLayer = true
        tintView.layer?.cornerRadius = 8.5
        tintView.layer?.backgroundColor = .clear
        view.addSubview(tintView)

        configureTableView()
        configureScrollView()

        noItemsLabel.textColor = .secondaryLabelColor
        noItemsLabel.alignment = .center
        noItemsLabel.translatesAutoresizingMaskIntoConstraints = false
        noItemsLabel.isHidden = false

        previewView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(noItemsLabel)
        view.addSubview(scrollView)
        view.addSubview(previewView)

        NSLayoutConstraint.activate([
            tintView.topAnchor.constraint(equalTo: view.topAnchor),
            tintView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tintView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            noItemsLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            noItemsLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            noItemsLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: previewView.topAnchor),

            previewView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        view.window?.acceptsMouseMovedEvents = true
        setUpHoverMonitor()
        resetScrollPosition()
        tableView.reloadData()
        if let controller = model?.activeTextView {
            styleView(using: controller)
        }
        setupEventMonitors()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        if let monitor = hoverMonitor {
            NSEvent.removeMonitor(monitor)
            hoverMonitor = nil
        }
    }

    private func setUpHoverMonitor() {
        guard hoverMonitor == nil else { return }
        hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            guard let self, let window = self.view.window else { return }
            let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            let viewPoint = self.view.convert(windowPoint, from: nil)
            let point = self.tableView.convert(viewPoint, from: self.view)
            self.updateHoveredRow(self.tableView.row(at: point))
        }
    }

    private func updateHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0,
           let previous = tableView.rowView(atRow: hoveredRow, makeIfNecessary: false),
           #available(macOS 26.0, *),
           let rowView = previous as? JumpToDefinitionRowView {
            rowView.isHovered = false
        }
        if row >= 0,
           #available(macOS 26.0, *),
           let next = tableView.rowView(atRow: row, makeIfNecessary: false) as? JumpToDefinitionRowView {
            next.isHovered = true
        }
        hoveredRow = row
    }

    private func setupEventMonitors() {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown]
        ) { [weak self] event in
            guard let self = self else { return event }

            switch event.type {
            case .keyDown:
                return checkKeyDownEvents(event)
            default:
                return event
            }
        }
    }

    private func checkKeyDownEvents(_ event: NSEvent) -> NSEvent? {
        guard model?.activeTextView?.snippetPlaceholderSession.isActive != true else {
            return event
        }
        switch event.keyCode {
        case 53: // Escape
            windowController?.close()
            return nil

        case 125, 126:  // Down/Up Arrow
            tableView.keyDown(with: event)
            return nil

        case 36, 48:  // Return/Tab
            self.applySelectedItem()
            return nil

        default:
            return event
        }
    }

    func styleView(using controller: TextViewController) {
        noItemsLabel.font = controller.font
        previewView.font = controller.font
        previewView.documentationFont = controller.font
        switch controller.systemAppearance {
        case .aqua:
            let color = controller.theme.background
            if color != .clear {
                let newColor = NSColor(
                    red: color.redComponent * 0.95,
                    green: color.greenComponent * 0.95,
                    blue: color.blueComponent * 0.95,
                    alpha: 1.0
                )
                tintView.layer?.backgroundColor = newColor.cgColor
            } else {
                tintView.layer?.backgroundColor = .clear
            }
        case .darkAqua:
            tintView.layer?.backgroundColor = controller.theme.background.cgColor
        default:
            return
        }
        updateSize(using: controller)
    }

    private var isJumpList: Bool {
        model?.items.first is JumpToDefinitionLink
    }

    func updateSize(using controller: TextViewController?) {
        guard model?.items.isEmpty == false && tableView.numberOfRows > 0 else {
            let size = NSSize(width: 256, height: noItemsLabel.fittingSize.height + 20)
            preferredContentSize = size
            windowController?.updateWindowSize(newSize: size)
            return
        }

        if controller != nil {
            cachedFont = controller?.font
        }

        guard let rowView = tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) else {
            return
        }

        let maxLength = min(
            (model?.items.reduce(0, { max($0, $1.label.count + ($1.detail?.count ?? 0)) }) ?? 16) + 4,
            64
        )
        let jump = isJumpList
        let newWidth: CGFloat
        if jump {
            let width = model?.items.reduce(CGFloat.zero) { result, item in
                let title = CGFloat(item.label.count) * 7.8
                let detail = CGFloat((item.detail ?? "").count) * 6.1
                return max(result, max(title, detail) + 12 + 20 + 8 + 12)
            } ?? 300
            newWidth = min(max(width, 300), 480)
        } else {
            newWidth = max(
                CGFloat(maxLength) * (controller?.font ?? cachedFont ?? NSFont.systemFont(ofSize: 12)).charWidth + 26,
                256
            )
        }

        let rowHeight = jump ? 44 : rowView.fittingSize.height

        let numberOfVisibleRows = min(CGFloat(model?.items.count ?? 0), SuggestionController.MAX_VISIBLE_ROWS)
        previewView.setPreferredMaxLayoutWidth(width: newWidth)
        var newHeight = rowHeight * numberOfVisibleRows + SuggestionController.WINDOW_PADDING * 2

        viewHeightConstraint?.isActive = false
        viewWidthConstraint?.isActive = false
        scrollViewHeightConstraint?.isActive = false

        scrollViewHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: newHeight)
        if !jump {
            newHeight += previewView.fittingSize.height
        }
        viewHeightConstraint = view.heightAnchor.constraint(equalToConstant: newHeight)
        viewWidthConstraint = view.widthAnchor.constraint(equalToConstant: newWidth)

        viewHeightConstraint?.isActive = true
        viewWidthConstraint?.isActive = true
        scrollViewHeightConstraint?.isActive = true

        view.updateConstraintsForSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()

        let newSize = NSSize(width: newWidth, height: newHeight)
        preferredContentSize = newSize
        windowController?.updateWindowSize(newSize: newSize)
    }

    func configureTableView() {
        tableView.delegate = self
        tableView.dataSource = self
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.allowsEmptySelection = false
        tableView.selectionHighlightStyle = .none
        tableView.style = .plain
        tableView.usesAutomaticRowHeights = true
        tableView.gridStyleMask = []
        tableView.target = self
        tableView.action = #selector(tableViewClicked(_:))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ItemsCell"))
        tableView.addTableColumn(column)
    }

    func configureScrollView() {
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.verticalScroller = NoSlotScroller()
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.verticalScrollElasticity = .allowed
        scrollView.contentInsets = NSEdgeInsets(
            top: SuggestionController.WINDOW_PADDING,
            left: 0,
            bottom: SuggestionController.WINDOW_PADDING,
            right: 0
        )
    }

    func onItemsUpdated() {
        resetScrollPosition()
        let jump = isJumpList
        tableView.rowHeight = jump ? 44 : 24
        tableView.usesAutomaticRowHeights = !jump
        tableView.selectionHighlightStyle = jump ? .none : .regular
        if let model {
            noItemsLabel.isHidden = !model.items.isEmpty
            scrollView.isHidden = model.items.isEmpty
            previewView.isHidden = jump || model.items.isEmpty
        }
        tableView.reloadData()
        if let activeTextView = model?.activeTextView {
            updateSize(using: activeTextView)
        }
    }

    @objc private func tableViewClicked(_ sender: Any?) {
        if NSApp.currentEvent?.clickCount == 2 {
            applySelectedItem()
        }
    }

    private func resetScrollPosition() {
        let clipView = scrollView.contentView

        // Scroll to the top of the content
        clipView.scroll(to: NSPoint(x: 0, y: -SuggestionController.WINDOW_PADDING))

        // Select the first item
        if model?.items.isEmpty == false {
            let count = model?.items.count ?? 0
            let current = tableView.selectedRow
            let row = model?.preserveSelectionOnNextUpdate == true && current >= 0 && current < count
                ? current
                : 0
            model?.preserveSelectionOnNextUpdate = false
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = tableView.convert(event.locationInWindow, from: nil)
        updateHoveredRow(tableView.row(at: point))
    }

    override func mouseExited(with event: NSEvent) {
        updateHoveredRow(-1)
    }

    func applySelectedItem() {
        let row = tableView.selectedRow
        guard row >= 0, row < model?.items.count ?? 0 else {
            return
        }
        if let model {
            model.applySelectedItem(item: model.items[tableView.selectedRow], window: view.window)
        }
    }
}

extension SuggestionViewController: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        model?.items.count ?? 0
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let model = model,
              row >= 0, row < model.items.count,
              let textView = model.activeTextView else {
            return nil
        }
        if model.items[row] is JumpToDefinitionLink {
            return NSView()
        }
        return NSHostingView(
            rootView: CodeSuggestionLabelView(
                suggestion: model.items[row],
                labelColor: textView.theme.text.color,
                secondaryLabelColor: textView.theme.text.color.withAlphaComponent(0.5),
                font: textView.font
            )
        )
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if #available(macOS 26.0, *),
           let model,
           row >= 0, row < model.items.count,
           let link = model.items[row] as? JumpToDefinitionLink {
            return JumpToDefinitionRowView(link: link, showsDivider: row < model.items.count - 1)
        }
        return CodeSuggestionRowView { [weak self] in
            self?.model?.activeTextView?.theme.background ?? NSColor.controlBackgroundColor
        }
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        // Only allow selection through keyboard navigation or single clicks
        NSApp.currentEvent?.type != .leftMouseDragged
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard tableView.selectedRow >= 0 else { return }
        if let model {
            let selectedItem = model.items[tableView.selectedRow]
            if selectedItem is JumpToDefinitionLink {
                model.didSelect(item: selectedItem)
                return
            }
            previewView.sourcePreview = model.syntaxHighlights(forIndex: tableView.selectedRow)
            previewView.documentation = selectedItem.documentation
            previewView.pathComponents = selectedItem.pathComponents ?? []
            previewView.targetRange = selectedItem.targetPosition
            previewView.hideIfEmpty()
            updateSize(using: nil)

            model.didSelect(item: selectedItem)
        }
    }
}
