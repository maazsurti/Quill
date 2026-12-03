import Foundation

struct NewProjectPackage: Sendable {
    func write(_ configuration: NewProjectConfiguration, at root: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "package", "init", "--type", "library", "--name", configuration.name]
        process.currentDirectoryURL = root
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw NewProjectError.repositoryFailed(error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NewProjectError.repositoryFailed(detail)
        }
    }
}

struct NewProjectRepository: Sendable {
    func initialize(at root: URL) throws -> URL {
        try run(["init"], at: root)
        try Data(gitignore.utf8).write(to: root.appendingPathComponent(".gitignore"))
        try run(["add", "--all"], at: root)
        try run(["commit", "-m", "Initial commit"], at: root)
        return root
    }

    private func run(_ arguments: [String], at root: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "GIT_DIR")
        environment.removeValue(forKey: "GIT_WORK_TREE")
        process.environment = environment
        let user = gitUser
        process.arguments = [
            "-c", "user.name=\(user.name)",
            "-c", "user.email=\(user.email)",
            "-C", root.path,
        ] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw NewProjectError.repositoryFailed(error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NewProjectError.repositoryFailed(detail)
        }
    }

    private var gitUser: (name: String, email: String) {
        let name = gitConfiguration("user.name") ?? "Quill"
        let email = gitConfiguration("user.email") ?? "quill@localhost"
        return (name, email)
    }

    private func gitConfiguration(_ key: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["config", "--global", key]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private var gitignore: String {
        #"""
        .DS_Store
        build/
        DerivedData/
        *.xcuserstate
        xcuserdata/
        """#
    }
}
