import CoreGraphics
import Foundation

struct EditorSnapshot: Equatable, Sendable {
    let url: URL
    let selection: NSRange?
    let scroll: CGPoint?
}

struct NavigationVisit: Equatable, Sendable {
    let url: URL
    var selection: NSRange?
    var scroll: CGPoint?

    var name: String { url.lastPathComponent }
    var folderName: String { url.deletingLastPathComponent().lastPathComponent }
}

enum NavigationDirection {
    case back
    case forward
}

struct NavigationHistory: Equatable {
    static let limit = 100

    private(set) var entries: [NavigationVisit] = []
    private(set) var position = -1

    var canGoBack: Bool { position > 0 }
    var canGoForward: Bool { position >= 0 && position < entries.count - 1 }

    var current: NavigationVisit? {
        entries.indices.contains(position) ? entries[position] : nil
    }

    var backEntries: [NavigationVisit] {
        guard position > 0 else { return [] }
        return entries[0..<position].reversed()
    }

    var forwardEntries: [NavigationVisit] {
        guard canGoForward else { return [] }
        return Array(entries[(position + 1)...])
    }

    mutating func updateCurrent(url: URL, selection: NSRange?, scroll: CGPoint?) {
        guard var entry = current, entry.url == url.standardizedFileURL else { return }
        if let selection {
            entry.selection = selection
        }
        if let scroll {
            entry.scroll = scroll
        }
        entries[position] = entry
    }

    mutating func clear() {
        entries.removeAll()
        position = -1
    }

    mutating func record(_ visit: NavigationVisit) {
        if entries.indices.contains(position), entries[position].url == visit.url {
            entries[position] = visit
            return
        }
        if position < entries.count - 1 {
            entries.removeSubrange((position + 1)...)
        }
        entries.append(visit)
        position = entries.count - 1
        if entries.count > Self.limit {
            entries.removeFirst(entries.count - Self.limit)
            position = entries.count - 1
        }
    }

    mutating func step(_ direction: NavigationDirection) -> NavigationVisit? {
        switch direction {
        case .back:
            guard canGoBack else { return nil }
            position -= 1
        case .forward:
            guard canGoForward else { return nil }
            position += 1
        }
        return entries[position]
    }

    mutating func dropCurrent() {
        guard entries.indices.contains(position) else { return }
        entries.remove(at: position)
        if position >= entries.count {
            position = entries.count - 1
        }
    }
}
