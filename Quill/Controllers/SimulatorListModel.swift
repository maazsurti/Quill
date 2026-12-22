import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class SimulatorListModel {
    enum Phase {
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var catalog = SimulatorCatalog(devices: [], deviceTypes: [], runtimes: [])
    private(set) var busyUDIDs: Set<String> = []
    private(set) var isCreating = false
    private(set) var failure: String?
    var selection: Set<String> = []
    @ObservationIgnored private var selectionAnchor: String?
    @ObservationIgnored private var selectionCursor: String?
    @ObservationIgnored private var isUpdatingSelectionProgrammatically = false
    var filter = ""

    var isLoaded: Bool {
        if case .ready = phase { return true }
        return false
    }

    var groups: [SimulatorGroup] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard query.isEmpty == false else { return catalog.groups }
        return catalog.groups.compactMap { group in
            let entries = group.simulators.filter { simulator in
                simulator.name.localizedCaseInsensitiveContains(query)
                    || (catalog.deviceType(for: simulator)?.name.localizedCaseInsensitiveContains(query) ?? false)
            }
            return entries.isEmpty ? nil : SimulatorGroup(runtime: group.runtime, simulators: entries)
        }
    }

    var selectedSimulators: [Simulator] {
        guard selection.isEmpty == false else { return [] }
        return catalog.groups.flatMap(\.simulators).filter { selection.contains($0.id) }
    }

    var selectedSimulator: Simulator? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return catalog.devices.first { $0.id == id }
    }

    var orderedVisibleSimulators: [Simulator] {
        groups.flatMap(\.simulators)
    }

    var visibleSimulatorIDs: Set<String> {
        Set(orderedVisibleSimulators.map(\.id))
    }

    var allVisibleSelected: Bool {
        let visible = visibleSimulatorIDs
        return visible.isEmpty == false && visible.isSubset(of: selection)
    }

    func selectAll() {
        let ordered = orderedVisibleSimulators
        guard ordered.isEmpty == false else { return }
        isUpdatingSelectionProgrammatically = true
        selection = Set(ordered.map(\.id))
        selectionAnchor = ordered.first?.id
        selectionCursor = ordered.last?.id
        isUpdatingSelectionProgrammatically = false
    }

    func deselectAll() {
        isUpdatingSelectionProgrammatically = true
        selection.removeAll()
        selectionAnchor = nil
        selectionCursor = nil
        isUpdatingSelectionProgrammatically = false
    }

    func noteUserSelectionChange() {
        guard isUpdatingSelectionProgrammatically == false else { return }
        if selection.count == 1, let id = selection.first {
            selectionAnchor = id
            selectionCursor = id
        } else if selection.isEmpty {
            selectionAnchor = nil
            selectionCursor = nil
        }
    }

    @discardableResult
    func moveSelection(by delta: Int, extending: Bool) -> String? {
        let ordered = orderedVisibleSimulators
        guard ordered.isEmpty == false else { return nil }

        let currentID = selectionCursor ?? selectionAnchor ?? ordered.first { selection.contains($0.id) }?.id
        let nextIndex: Int
        if let currentID, let currentIndex = ordered.firstIndex(where: { $0.id == currentID }) {
            nextIndex = max(0, min(ordered.count - 1, currentIndex + delta))
        } else {
            nextIndex = delta >= 0 ? 0 : ordered.count - 1
        }

        let nextID = ordered[nextIndex].id
        isUpdatingSelectionProgrammatically = true
        if extending {
            let anchorID = selectionAnchor ?? currentID ?? nextID
            let anchorIndex = ordered.firstIndex(where: { $0.id == anchorID }) ?? nextIndex
            let lower = min(anchorIndex, nextIndex)
            let upper = max(anchorIndex, nextIndex)
            selection = Set(ordered[lower...upper].map(\.id))
            selectionAnchor = ordered[anchorIndex].id
            selectionCursor = nextID
        } else {
            selection = [nextID]
            selectionAnchor = nextID
            selectionCursor = nextID
        }
        isUpdatingSelectionProgrammatically = false
        return nextID
    }

    func load() async {
        do {
            let catalog = try await SimulatorService().catalog()
            self.catalog = catalog
            phase = .ready
            let availableIDs = Set(catalog.devices.map(\.id))
            selection.formIntersection(availableIDs)
        } catch {
            if case .ready = phase {
                failure = error.localizedDescription
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func create(name: String, deviceType: SimulatorDeviceType, runtime: SimulatorRuntime) async throws {
        isCreating = true
        defer { isCreating = false }
        let udid = try await SimulatorService().create(
            name: name,
            deviceType: deviceType.identifier,
            runtime: runtime.identifier
        )
        selection = [udid]
        await load()
        NotificationCenter.default.post(name: .simulatorsChanged, object: nil)
    }

    func boot(_ simulator: Simulator) async {
        await perform([simulator]) { try await SimulatorService().boot(udid: $0.id) }
    }

    func boot(_ simulators: [Simulator]) async {
        await perform(simulators) { try await SimulatorService().boot(udid: $0.id) }
    }

    func shutdown(_ simulator: Simulator) async {
        await perform([simulator]) { try await SimulatorService().shutdown(udid: $0.id) }
    }

    func shutdown(_ simulators: [Simulator]) async {
        await perform(simulators) { try await SimulatorService().shutdown(udid: $0.id) }
    }

    func rename(_ simulator: Simulator, name: String) async {
        await perform([simulator]) { try await SimulatorService().rename(udid: $0.id, name: name) }
    }

    func erase(_ simulator: Simulator) async {
        await perform([simulator]) { try await SimulatorService().erase(udid: $0.id) }
    }

    func erase(_ simulators: [Simulator]) async {
        await perform(simulators) { try await SimulatorService().erase(udid: $0.id) }
    }

    func delete(_ simulator: Simulator) async {
        await delete([simulator])
    }

    func delete(_ simulators: [Simulator]) async {
        await perform(simulators) { try await SimulatorService().delete(udid: $0.id) }
        selection.subtract(simulators.map(\.id))
    }

    func togglePower(_ simulator: Simulator) async {
        if simulator.isBooted {
            await shutdown(simulator)
        } else {
            await boot(simulator)
        }
    }

    func openInSimulator(_ simulator: Simulator) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator") != nil {
            process.arguments = ["-b", "com.apple.iphonesimulator", "--args", "-CurrentDeviceUDID", simulator.id]
        } else {
            process.arguments = ["-b", "com.apple.dt.Devices"]
        }
        do {
            try process.run()
        } catch {
            failure = error.localizedDescription
        }
    }

    func revealData(_ simulator: Simulator) {
        guard simulator.dataPath.isEmpty == false else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: simulator.dataPath)
    }

    @discardableResult
    func copyIdentifier(_ simulator: Simulator) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let success = pasteboard.setString(simulator.id, forType: .string)
        if success == false {
            failure = "Couldn't copy the identifier to the clipboard."
        }
        return success
    }

    func dismissFailure() {
        failure = nil
    }

    private func perform(_ simulators: [Simulator], action: (Simulator) async throws -> Void) async {
        guard simulators.isEmpty == false else { return }
        let ids = simulators.map(\.id)
        busyUDIDs.formUnion(ids)
        defer { busyUDIDs.subtract(ids) }
        var firstError: String?
        for simulator in simulators {
            do {
                try await action(simulator)
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }
        if let firstError {
            failure = firstError
        }
        await load()
        NotificationCenter.default.post(name: .simulatorsChanged, object: nil)
    }
}

extension Notification.Name {
    static let simulatorsChanged = Notification.Name("Quill.simulatorsChanged")
}
