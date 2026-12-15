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
    var selection: String?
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

    var selectedSimulator: Simulator? {
        guard let selection else { return nil }
        return catalog.devices.first { $0.id == selection }
    }

    func load() async {
        do {
            let catalog = try await SimulatorService().catalog()
            self.catalog = catalog
            phase = .ready
            if let selection, catalog.devices.contains(where: { $0.id == selection }) == false {
                self.selection = nil
            }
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
        selection = udid
        await load()
        NotificationCenter.default.post(name: .simulatorsChanged, object: nil)
    }

    func boot(_ simulator: Simulator) async {
        await perform(simulator) { try await SimulatorService().boot(udid: simulator.id) }
    }

    func shutdown(_ simulator: Simulator) async {
        await perform(simulator) { try await SimulatorService().shutdown(udid: simulator.id) }
    }

    func rename(_ simulator: Simulator, name: String) async {
        await perform(simulator) { try await SimulatorService().rename(udid: simulator.id, name: name) }
    }

    func erase(_ simulator: Simulator) async {
        await perform(simulator) { try await SimulatorService().erase(udid: simulator.id) }
    }

    func delete(_ simulator: Simulator) async {
        await perform(simulator) { try await SimulatorService().delete(udid: simulator.id) }
        if selection == simulator.id {
            selection = nil
        }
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

    private func perform(_ simulator: Simulator, action: () async throws -> Void) async {
        busyUDIDs.insert(simulator.id)
        defer { busyUDIDs.remove(simulator.id) }
        do {
            try await action()
        } catch {
            failure = error.localizedDescription
            return
        }
        await load()
        NotificationCenter.default.post(name: .simulatorsChanged, object: nil)
    }
}

extension Notification.Name {
    static let simulatorsChanged = Notification.Name("Quill.simulatorsChanged")
}
