import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    var newProjectRequest = 0

    func requestNewProject() {
        newProjectRequest += 1
    }
}
