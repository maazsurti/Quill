import Foundation
import Observation

@MainActor
@Observable
final class RunningAppsStore {
    static let shared = RunningAppsStore()

    struct Entry: Identifiable {
        let id: UUID
        let projectKey: String
        let projectName: String
        let scheme: String
        let destination: Destination
        let bundleID: String
        let owner: WorkspaceController
        let startedAt: Date
        var pid: Int32?
    }

    private(set) var entries: [Entry] = []

    func register(
        projectKey: String,
        projectName: String,
        scheme: String,
        destination: Destination,
        bundleID: String,
        owner: WorkspaceController
    ) -> UUID {
        let id = UUID()
        entries.append(Entry(
            id: id,
            projectKey: projectKey,
            projectName: projectName,
            scheme: scheme,
            destination: destination,
            bundleID: bundleID,
            owner: owner,
            startedAt: .now
        ))
        return id
    }

    func updatePID(_ pid: Int32, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].pid = pid
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func stop(_ entry: Entry) {
        let owner = entry.owner
        remove(id: entry.id)
        owner.stopOwnWork()
    }

    func entries(forProjectKey projectKey: String) -> [Entry] {
        entries.filter { $0.projectKey == projectKey }
    }
}
