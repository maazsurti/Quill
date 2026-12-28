import CryptoKit
import Darwin
import Foundation

struct SliceProjectContext: Sendable {
    let container: XcodeContainer
    let scheme: String?
    let derivedDataPath: URL
    let simulatorUDID: String?
}

struct SliceLoadResult: Sendable {
    let className: String
    let kind: String
    let compileMs: Double
    let loadMs: Double
    let dlopenMs: Double
    let previewURL: URL?
}

enum SliceError: LocalizedError {
    case notSwiftFile
    case noSliceClassFound(String)
    case commandFailed(String)
    case hostTimedOut
    case hostRejected(String)

    var errorDescription: String? {
        switch self {
        case .notSwiftFile:
            "Open a Swift file containing a UIViewController or UIView to slice."
        case let .noSliceClassFound(file):
            "No UIViewController or UIView subclass found in \(file)."
        case let .commandFailed(message):
            message
        case .hostTimedOut:
            "Timed out waiting for QuillSlice host on the booted iOS Simulator."
        case let .hostRejected(message):
            message
        }
    }
}

enum SliceService {
    static let port: UInt16 = 47321
    static let hostBundleID = "app.quill.QuillSliceHost"
    private static let hostVersion = "v4-interactive"
    private static let agentVersion = "v3-agent"

    private static let cacheLock = NSLock()
    private static nonisolated(unsafe) var cachedSDKPath: String?
    private static nonisolated(unsafe) var cachedSwiftcPath: String?
    private static nonisolated(unsafe) var cachedClangPath: String?
    private static nonisolated(unsafe) var cachedLdPath: String?
    private static nonisolated(unsafe) var cachedArtifacts: [String: (mtime: Date, artifacts: ProjectBuildArtifacts)] = [:]
    private static nonisolated(unsafe) var cachedDylibs: [String: (dylibPath: String, entrySymbol: String)] = [:]
    private static nonisolated(unsafe) var installedApps: [String: Date] = [:]

    private static var workDir: URL {
        URL(fileURLWithPath: "/tmp/quill-slice", isDirectory: true)
    }

    struct SliceTargetInfo: Sendable {
        let className: String
        let initParamLabel: String?
        let initParamType: String?
        let isLikelyView: Bool
    }

    static func slice(
        fileURL: URL,
        wrapInNav: Bool = true,
        project: SliceProjectContext? = nil
    ) async throws -> SliceLoadResult {
        guard fileURL.pathExtension.lowercased() == "swift" else {
            throw SliceError.notSwiftFile
        }
        let source = try String(contentsOf: fileURL, encoding: .utf8)
        guard let targetInfo = detectSliceTarget(in: source) else {
            throw SliceError.noSliceClassFound(fileURL.lastPathComponent)
        }
        try ensureDirectories()
        let sdkPath = try await simulatorSDKPath()
        let swiftcPath = try await resolvedSwiftcPath()
        let clangPath = try await resolvedClangPath()
        let ldPath = try? await resolvedLdPath()
        let targetTriple = "\(currentArch())-apple-ios17.0-simulator"

        if let project {
            return try await sliceInProject(
                fileURL: fileURL,
                source: source,
                targetInfo: targetInfo,
                wrapInNav: wrapInNav,
                project: project,
                sdkPath: sdkPath,
                swiftcPath: swiftcPath,
                clangPath: clangPath,
                ldPath: ldPath,
                targetTriple: targetTriple
            )
        }
        return try await sliceStandalone(
            fileURL: fileURL,
            targetInfo: targetInfo,
            wrapInNav: wrapInNav,
            sdkPath: sdkPath,
            swiftcPath: swiftcPath,
            clangPath: clangPath,
            targetTriple: targetTriple
        )
    }

    private static func sliceStandalone(
        fileURL: URL,
        targetInfo: SliceTargetInfo,
        wrapInNav: Bool,
        sdkPath: String,
        swiftcPath: String,
        clangPath: String,
        targetTriple: String
    ) async throws -> SliceLoadResult {
        let frontendPath = URL(fileURLWithPath: swiftcPath)
            .deletingLastPathComponent()
            .appendingPathComponent("swift-frontend")
            .path
        let swiftLibDir = URL(fileURLWithPath: swiftcPath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("lib/swift/iphonesimulator")
            .path

        let stamp = String(Int64(Date().timeIntervalSince1970 * 1_000_000))
        let moduleName = "QuillSlice_\(stamp)"
        let objectURL = workDir.appendingPathComponent("slice-\(stamp).o")
        let dylibURL = workDir.appendingPathComponent("slice-\(stamp).dylib")
        let cacheURL = workDir.appendingPathComponent("module-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)

        let compileStart = CFAbsoluteTimeGetCurrent()
        try await runProcess(
            frontendPath,
            arguments: [
                "-emit-object", fileURL.path,
                "-o", objectURL.path,
                "-sdk", sdkPath,
                "-target", targetTriple,
                "-module-name", moduleName,
                "-module-cache-path", cacheURL.path,
                "-Onone",
                "-swift-version", "5"
            ]
        )
        try await runProcess(
            clangPath,
            arguments: [
                "-dynamiclib", objectURL.path,
                "-o", dylibURL.path,
                "-isysroot", sdkPath,
                "-target", targetTriple,
                "-install_name", "@rpath/\(dylibURL.lastPathComponent)",
                "-L", swiftLibDir,
                "-Xlinker", "-rpath",
                "-Xlinker", "/usr/lib/swift"
            ]
        )
        try? FileManager.default.removeItem(at: objectURL)
        let compileMs = ((CFAbsoluteTimeGetCurrent() - compileStart) * 10000).rounded() / 10

        let qualifiedName = "\(moduleName).\(targetInfo.className)"
        var response: SliceHostResponse
        do {
            response = try await Task.detached(priority: .userInitiated) {
                try sendSliceRequest(
                    dylibPath: dylibURL.path,
                    className: qualifiedName,
                    entrySymbol: nil,
                    wrapInNav: wrapInNav,
                    expectedBundleID: hostBundleID
                )
            }.value
        } catch {
            try await buildAndLaunchHost(sdkPath: sdkPath, swiftcPath: swiftcPath, target: targetTriple)
            response = try await Task.detached(priority: .userInitiated) {
                try sendSliceRequest(
                    dylibPath: dylibURL.path,
                    className: qualifiedName,
                    entrySymbol: nil,
                    wrapInNav: wrapInNav,
                    expectedBundleID: hostBundleID
                )
            }.value
        }

        guard response.ok else {
            throw SliceError.hostRejected(response.error ?? "Slice host rejected request.")
        }

        let previewURL = response.previewPath.map { URL(fileURLWithPath: $0) }
        return SliceLoadResult(
            className: response.className ?? qualifiedName,
            kind: response.kind ?? "UIViewController",
            compileMs: compileMs,
            loadMs: response.loadMs ?? 0,
            dlopenMs: response.dlopenMs ?? 0,
            previewURL: previewURL
        )
    }

    private struct ProjectBuildArtifacts {
        let appURL: URL
        let bundleID: String
        let moduleName: String
        let minOSVersion: String
        let siblingFiles: [String]
        let searchPaths: [String]
        let frameworkPaths: [String]
        let pluginPaths: [String]
    }

    private static func sliceInProject(
        fileURL: URL,
        source: String,
        targetInfo: SliceTargetInfo,
        wrapInNav: Bool,
        project: SliceProjectContext,
        sdkPath: String,
        swiftcPath: String,
        clangPath: String,
        ldPath: String?,
        targetTriple: String
    ) async throws -> SliceLoadResult {
        let udid = project.simulatorUDID ?? "booted"
        let artifacts = try await ensureProjectArtifacts(project: project, udid: udid)
        let effectiveTarget = "\(currentArch())-apple-ios\(artifacts.minOSVersion)-simulator"
        let frontendPath = URL(fileURLWithPath: swiftcPath)
            .deletingLastPathComponent()
            .appendingPathComponent("swift-frontend")
            .path
        let swiftLibDir = URL(fileURLWithPath: swiftcPath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("lib/swift/iphonesimulator")
            .path

        let hostReadyInitially = isHostListening()
        let hostLaunchTask: Task<Void, Error>?
        if !hostReadyInitially {
            hostLaunchTask = Task {
                try await ensureAgentHost(
                    appURL: artifacts.appURL,
                    bundleID: artifacts.bundleID,
                    udid: udid,
                    sdkPath: sdkPath,
                    swiftcPath: swiftcPath,
                    clangPath: clangPath,
                    targetTriple: effectiveTarget
                )
            }
        } else {
            hostLaunchTask = nil
        }

        let appMtime = fileModificationDate(artifacts.appURL.appendingPathComponent("Info.plist")) ?? .distantPast
        let cacheKey = dylibCacheKey(
            filePath: fileURL.standardizedFileURL.path,
            source: source,
            wrapInNav: wrapInNav,
            moduleName: artifacts.moduleName,
            className: targetInfo.className,
            appMtime: appMtime
        )

        let dylibPath: String
        let entrySymbol: String
        let compileMs: Double

        if let cached = cacheLock.withLock({ cachedDylibs[cacheKey] }),
           FileManager.default.fileExists(atPath: cached.dylibPath) {
            dylibPath = cached.dylibPath
            entrySymbol = cached.entrySymbol
            compileMs = 0
        } else {
            let stamp = String(Int64(Date().timeIntervalSince1970 * 1_000_000))
            let newEntrySymbol = "quill_slice_make_vc_\(stamp)"
            let dylibURL = workDir.appendingPathComponent("slice-\(stamp).dylib")
            let cacheURL = workDir.appendingPathComponent("module-cache", isDirectory: true)
            try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)

            var commonArgs: [String] = [
                "-sdk", sdkPath,
                "-target", effectiveTarget,
                "-module-cache-path", cacheURL.path,
                "-D", "DEBUG",
                "-Onone",
                "-swift-version", "5"
            ]
            for path in artifacts.searchPaths {
                commonArgs += ["-I", path]
            }
            for path in artifacts.frameworkPaths {
                commonArgs += ["-F", path]
            }
            for path in artifacts.pluginPaths {
                commonArgs += ["-plugin-path", path]
            }
            let toolchainPlugins = URL(fileURLWithPath: swiftcPath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("lib/swift/host/plugins")
                .path
            if FileManager.default.fileExists(atPath: toolchainPlugins) {
                commonArgs += ["-plugin-path", toolchainPlugins]
            }
            let platformPlugins = URL(fileURLWithPath: sdkPath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Developer/usr/lib/swift/host/plugins")
                .path
            if FileManager.default.fileExists(atPath: platformPlugins) {
                commonArgs += ["-plugin-path", platformPlugins]
            }
            let macPlugins = URL(fileURLWithPath: swiftcPath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins")
                .path
            if FileManager.default.fileExists(atPath: macPlugins) {
                commonArgs += ["-plugin-path", macPlugins]
            }

            let productsDir = project.derivedDataPath.appendingPathComponent("Build/Products/Debug-iphonesimulator", isDirectory: true)
            let moduleFile = productsDir.appendingPathComponent("\(artifacts.moduleName).swiftmodule")
            let compileStart = CFAbsoluteTimeGetCurrent()
            var objectFiles: [String] = []
            var tempFiles: [URL] = []
            defer {
                for url in tempFiles {
                    try? FileManager.default.removeItem(at: url)
                }
            }

            var compiledFast = false
            if FileManager.default.fileExists(atPath: moduleFile.path) {
                let combinedSourceURL = workDir.appendingPathComponent("slice-src-\(stamp).swift")
                let combinedObjectURL = workDir.appendingPathComponent("slice-obj-\(stamp).o")
                let shim = makeEntryShim(targetInfo: targetInfo, entrySymbol: newEntrySymbol, wrapInNav: wrapInNav, includeImports: false)
                let combinedSource = "@testable import \(artifacts.moduleName)\nimport Foundation\nimport UIKit\n" + source + "\n" + shim
                try combinedSource.write(to: combinedSourceURL, atomically: true, encoding: .utf8)
                tempFiles.append(contentsOf: [combinedSourceURL, combinedObjectURL])

                var fastArgs: [String] = [
                    "-emit-object",
                    "-primary-file", combinedSourceURL.path,
                    "-o", combinedObjectURL.path,
                    "-module-name", "QuillSlice_\(stamp)",
                    "-disable-availability-checking"
                ]
                fastArgs.append(contentsOf: commonArgs)
                do {
                    try await runProcess(frontendPath, arguments: fastArgs)
                    objectFiles = [combinedObjectURL.path]
                    compiledFast = true
                } catch {
                    compiledFast = false
                }
            }

            if !compiledFast {
                let entrySourceURL = workDir.appendingPathComponent("entry-\(stamp).swift")
                let entrySource = makeEntryShim(targetInfo: targetInfo, entrySymbol: newEntrySymbol, wrapInNav: wrapInNav, includeImports: true)
                try entrySource.write(to: entrySourceURL, atomically: true, encoding: .utf8)
                let fileObjectURL = workDir.appendingPathComponent("slice-file-\(stamp).o")
                let entryObjectURL = workDir.appendingPathComponent("slice-entry-\(stamp).o")
                tempFiles.append(contentsOf: [entrySourceURL, fileObjectURL, entryObjectURL])

                let standardizedTargetPath = fileURL.standardizedFileURL.path
                let siblings = artifacts.siblingFiles.filter {
                    URL(fileURLWithPath: $0).standardizedFileURL.path != standardizedTargetPath
                }

                var fallbackArgs: [String] = [
                    "-emit-object",
                    "-primary-file", fileURL.path,
                    "-primary-file", entrySourceURL.path,
                    "-o", fileObjectURL.path,
                    "-o", entryObjectURL.path,
                    "-module-name", artifacts.moduleName
                ]
                fallbackArgs.append(contentsOf: commonArgs)
                fallbackArgs.append(contentsOf: siblings)
                try await runProcess(frontendPath, arguments: fallbackArgs)
                objectFiles = [fileObjectURL.path, entryObjectURL.path]
            }

            try await linkDylib(
                objectFiles: objectFiles,
                outputURL: dylibURL,
                minOSVersion: artifacts.minOSVersion,
                sdkPath: sdkPath,
                swiftLibDir: swiftLibDir,
                targetTriple: effectiveTarget,
                ldPath: ldPath,
                clangPath: clangPath
            )

            compileMs = ((CFAbsoluteTimeGetCurrent() - compileStart) * 10000).rounded() / 10
            dylibPath = dylibURL.path
            entrySymbol = newEntrySymbol
            cacheLock.withLock {
                cachedDylibs[cacheKey] = (dylibPath: dylibPath, entrySymbol: entrySymbol)
            }
        }

        if let hostLaunchTask {
            try await hostLaunchTask.value
        }

        var response = try await sendSliceWithRetry(
            dylibPath: dylibPath,
            className: "\(artifacts.moduleName).\(targetInfo.className)",
            entrySymbol: entrySymbol,
            wrapInNav: wrapInNav,
            expectedBundleID: artifacts.bundleID,
            artifacts: artifacts,
            udid: udid,
            sdkPath: sdkPath,
            swiftcPath: swiftcPath,
            clangPath: clangPath,
            targetTriple: effectiveTarget
        )

        if !response.ok, response.bundleID != artifacts.bundleID {
            try await ensureAgentHost(
                appURL: artifacts.appURL,
                bundleID: artifacts.bundleID,
                udid: udid,
                sdkPath: sdkPath,
                swiftcPath: swiftcPath,
                clangPath: clangPath,
                targetTriple: effectiveTarget
            )
            response = try await sendSliceWithRetry(
                dylibPath: dylibPath,
                className: "\(artifacts.moduleName).\(targetInfo.className)",
                entrySymbol: entrySymbol,
                wrapInNav: wrapInNav,
                expectedBundleID: artifacts.bundleID,
                artifacts: artifacts,
                udid: udid,
                sdkPath: sdkPath,
                swiftcPath: swiftcPath,
                clangPath: clangPath,
                targetTriple: effectiveTarget
            )
        }

        guard response.ok else {
            throw SliceError.hostRejected(response.error ?? "Slice host rejected request.")
        }

        let previewURL = response.previewPath.map { URL(fileURLWithPath: $0) }
        return SliceLoadResult(
            className: response.className ?? "\(artifacts.moduleName).\(targetInfo.className)",
            kind: response.kind ?? (targetInfo.isLikelyView ? "UIView" : "UIViewController"),
            compileMs: compileMs,
            loadMs: response.loadMs ?? 0,
            dlopenMs: response.dlopenMs ?? 0,
            previewURL: previewURL
        )
    }

    private static func sendSliceWithRetry(
        dylibPath: String,
        className: String,
        entrySymbol: String,
        wrapInNav: Bool,
        expectedBundleID: String,
        artifacts: ProjectBuildArtifacts,
        udid: String,
        sdkPath: String,
        swiftcPath: String,
        clangPath: String,
        targetTriple: String
    ) async throws -> SliceHostResponse {
        var response: SliceHostResponse
        do {
            response = try await Task.detached(priority: .userInitiated) {
                try sendSliceRequest(
                    dylibPath: dylibPath,
                    className: className,
                    entrySymbol: entrySymbol,
                    wrapInNav: wrapInNav,
                    expectedBundleID: expectedBundleID
                )
            }.value
        } catch {
            try await ensureAgentHost(
                appURL: artifacts.appURL,
                bundleID: artifacts.bundleID,
                udid: udid,
                sdkPath: sdkPath,
                swiftcPath: swiftcPath,
                clangPath: clangPath,
                targetTriple: targetTriple
            )
            response = try await Task.detached(priority: .userInitiated) {
                try sendSliceRequest(
                    dylibPath: dylibPath,
                    className: className,
                    entrySymbol: entrySymbol,
                    wrapInNav: wrapInNav,
                    expectedBundleID: expectedBundleID
                )
            }.value
        }

        if !response.ok, response.error == "RETRY_NO_WINDOW" {
            for _ in 0..<12 {
                try await Task.sleep(for: .milliseconds(250))
                response = try await Task.detached(priority: .userInitiated) {
                    try sendSliceRequest(
                        dylibPath: dylibPath,
                        className: className,
                        entrySymbol: entrySymbol,
                        wrapInNav: wrapInNav,
                        expectedBundleID: expectedBundleID
                    )
                }.value
                if response.ok || response.error != "RETRY_NO_WINDOW" {
                    break
                }
            }
        }
        return response
    }

    private static func linkDylib(
        objectFiles: [String],
        outputURL: URL,
        minOSVersion: String,
        sdkPath: String,
        swiftLibDir: String,
        targetTriple: String,
        ldPath: String?,
        clangPath: String
    ) async throws {
        if let ldPath {
            var ldArgs: [String] = [
                "-dylib",
                "-arch", currentArch(),
                "-platform_version", "ios-simulator", minOSVersion, minOSVersion,
                "-syslibroot", sdkPath,
                "-L", swiftLibDir,
                "-undefined", "dynamic_lookup",
                "-rpath", "@executable_path/Frameworks",
                "-rpath", "/usr/lib/swift",
                "-o", outputURL.path
            ]
            ldArgs.append(contentsOf: objectFiles)
            do {
                try await runProcess(ldPath, arguments: ldArgs)
                return
            } catch {
            }
        }
        var clangArgs: [String] = ["-dynamiclib"]
        clangArgs.append(contentsOf: objectFiles)
        clangArgs.append(contentsOf: [
            "-o", outputURL.path,
            "-isysroot", sdkPath,
            "-target", targetTriple,
            "-install_name", "@rpath/\(outputURL.lastPathComponent)",
            "-L", swiftLibDir,
            "-Xlinker", "-undefined",
            "-Xlinker", "dynamic_lookup",
            "-Xlinker", "-rpath",
            "-Xlinker", "@executable_path/Frameworks",
            "-Xlinker", "-rpath",
            "-Xlinker", "/usr/lib/swift"
        ])
        try await runProcess(clangPath, arguments: clangArgs)
    }

    private static func dylibCacheKey(
        filePath: String,
        source: String,
        wrapInNav: Bool,
        moduleName: String,
        className: String,
        appMtime: Date
    ) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(filePath.utf8))
        hasher.update(data: Data([wrapInNav ? 1 : 0]))
        hasher.update(data: Data(moduleName.utf8))
        hasher.update(data: Data(className.utf8))
        hasher.update(data: Data("\(appMtime.timeIntervalSince1970)".utf8))
        hasher.update(data: Data(source.utf8))
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func fileModificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    private static func makeEntryShim(
        targetInfo: SliceTargetInfo,
        entrySymbol: String,
        wrapInNav: Bool,
        includeImports: Bool = true
    ) -> String {
        let ctorCall: String
        if let label = targetInfo.initParamLabel, let typeName = targetInfo.initParamType {
            ctorCall = """
            guard let dep = quillFindDependency(\(typeName).self, from: [sceneDelegatePtr, rootVCPtr]) else {
                return nil
            }
            let vc = \(targetInfo.className)(\(label): dep)
            """
        } else if targetInfo.isLikelyView {
            ctorCall = """
            let wrapper = UIViewController()
            wrapper.view.backgroundColor = .systemBackground
            let sliceView = \(targetInfo.className)(frame: .zero)
            sliceView.translatesAutoresizingMaskIntoConstraints = false
            wrapper.view.addSubview(sliceView)
            NSLayoutConstraint.activate([
                sliceView.leadingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.leadingAnchor),
                sliceView.trailingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.trailingAnchor),
                sliceView.topAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.topAnchor),
                sliceView.bottomAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.bottomAnchor)
            ])
            let vc = wrapper
            """
        } else {
            ctorCall = "let vc = \(targetInfo.className)()"
        }

        let returnExpr = wrapInNav
            ? "return Unmanaged.passRetained(UINavigationController(rootViewController: vc)).toOpaque()"
            : "return Unmanaged.passRetained(vc).toOpaque()"

        let imports = includeImports ? "import Foundation\nimport UIKit\n\n" : ""

        return """
        \(imports)private func quillFindDependency<T>(_ type: T.Type, from roots: [UnsafeMutableRawPointer?]) -> T? {
            var visited: Set<ObjectIdentifier> = []
            func search(_ value: Any, depth: Int) -> T? {
                if let match = value as? T {
                    return match
                }
                guard depth > 0 else { return nil }
                if value is UIView || value is CALayer { return nil }
                let mirror = Mirror(reflecting: value)
                if mirror.displayStyle == .optional {
                    if let first = mirror.children.first {
                        return search(first.value, depth: depth - 1)
                    }
                    return nil
                }
                if mirror.displayStyle == .class {
                    let id = ObjectIdentifier(value as AnyObject)
                    if !visited.insert(id).inserted { return nil }
                }
                var current: Mirror? = mirror
                while let m = current {
                    for child in m.children {
                        if let match = search(child.value, depth: depth - 1) {
                            return match
                        }
                    }
                    current = m.superclassMirror
                }
                return nil
            }
            for maxDepth in 1...3 {
                visited.removeAll(keepingCapacity: true)
                for raw in roots {
                    guard let raw else { continue }
                    let object = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
                    if let match = search(object, depth: maxDepth) {
                        return match
                    }
                }
            }
            return nil
        }

        @MainActor
        @_cdecl("\(entrySymbol)")
        public func \(entrySymbol)(
            _ sceneDelegatePtr: UnsafeMutableRawPointer?,
            _ rootVCPtr: UnsafeMutableRawPointer?
        ) -> UnsafeMutableRawPointer? {
            \(ctorCall)
            \(returnExpr)
        }
        """
    }

    private static func ensureProjectArtifacts(
        project: SliceProjectContext,
        udid: String
    ) async throws -> ProjectBuildArtifacts {
        let productsDir = project.derivedDataPath.appendingPathComponent("Build/Products/Debug-iphonesimulator", isDirectory: true)
        let cacheKey = "\(project.derivedDataPath.path)|\(project.scheme ?? "")"
        if let cached = cacheLock.withLock({ cachedArtifacts[cacheKey] }),
           let currentMtime = fileModificationDate(cached.artifacts.appURL.appendingPathComponent("Info.plist")),
           currentMtime == cached.mtime {
            return cached.artifacts
        }
        if let existing = discoverArtifacts(in: project.derivedDataPath, productsDir: productsDir, scheme: project.scheme) {
            if let mtime = fileModificationDate(existing.appURL.appendingPathComponent("Info.plist")) {
                cacheLock.withLock { cachedArtifacts[cacheKey] = (mtime: mtime, artifacts: existing) }
            }
            return existing
        }

        let scheme = project.scheme ?? project.container.name
        var args = project.container.xcodebuildArguments
        args += [
            "-scheme", scheme,
            "-configuration", "Debug",
            "-destination", udid == "booted" ? "generic/platform=iOS Simulator" : "id=\(udid)",
            "-derivedDataPath", project.derivedDataPath.path,
            "build"
        ]
        _ = try await runProcess("/usr/bin/xcodebuild", arguments: args, cwd: project.container.workingDirectory)

        guard let built = discoverArtifacts(in: project.derivedDataPath, productsDir: productsDir, scheme: project.scheme) else {
            throw SliceError.commandFailed("Could not locate built simulator .app or SwiftFileList in \(project.derivedDataPath.path).")
        }
        if let mtime = fileModificationDate(built.appURL.appendingPathComponent("Info.plist")) {
            cacheLock.withLock { cachedArtifacts[cacheKey] = (mtime: mtime, artifacts: built) }
        }
        return built
    }

    private static func discoverArtifacts(
        in derivedDataPath: URL,
        productsDir: URL,
        scheme: String?
    ) -> ProjectBuildArtifacts? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: productsDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        let apps = entries.filter { $0.pathExtension == "app" }
        guard let appURL = apps.first(where: { $0.deletingPathExtension().lastPathComponent == scheme }) ?? apps.first else {
            return nil
        }

        let plistURL = appURL.appendingPathComponent("Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              let executable = plist["CFBundleExecutable"] as? String else {
            return nil
        }

        let moduleName = executable.replacingOccurrences(of: " ", with: "_")
        let minOSVersion = (plist["MinimumOSVersion"] as? String) ?? "17.0"
        let intermediatesDir = derivedDataPath.appendingPathComponent("Build/Intermediates.noindex", isDirectory: true)
        guard let fileListURL = findSwiftFileList(in: intermediatesDir, targetName: executable) else {
            return nil
        }
        let rawList = (try? String(contentsOf: fileListURL, encoding: .utf8)) ?? ""
        let siblingFiles = rawList
            .components(separatedBy: .newlines)
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    .replacingOccurrences(of: "\\ ", with: " ")
            }
            .filter { !$0.isEmpty && $0.hasSuffix(".swift") }

        var searchPaths: Set<String> = [productsDir.path]
        var frameworkPaths: Set<String> = [productsDir.path]
        let pkgFrameworks = productsDir.appendingPathComponent("PackageFrameworks", isDirectory: true)
        if fm.fileExists(atPath: pkgFrameworks.path) {
            frameworkPaths.insert(pkgFrameworks.path)
            searchPaths.insert(pkgFrameworks.path)
        }
        if let productItems = try? fm.contentsOfDirectory(at: productsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for item in productItems {
                if item.pathExtension == "swiftmodule" {
                    searchPaths.insert(productsDir.path)
                } else if item.pathExtension == "framework" {
                    frameworkPaths.insert(productsDir.path)
                }
            }
        }

        var pluginPaths: Set<String> = []
        let macProductsDir = derivedDataPath.appendingPathComponent("Build/Products/Debug", isDirectory: true)
        if fm.fileExists(atPath: macProductsDir.path) {
            pluginPaths.insert(macProductsDir.path)
        }

        return ProjectBuildArtifacts(
            appURL: appURL,
            bundleID: bundleID,
            moduleName: moduleName,
            minOSVersion: minOSVersion,
            siblingFiles: siblingFiles,
            searchPaths: Array(searchPaths).sorted(),
            frameworkPaths: Array(frameworkPaths).sorted(),
            pluginPaths: Array(pluginPaths).sorted()
        )
    }

    private static func findSwiftFileList(in dir: URL, targetName: String) -> URL? {
        let fm = FileManager.default
        let targetFileName = "\(targetName).SwiftFileList"
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return nil
        }
        var fallback: URL?
        for case let url as URL in enumerator {
            if url.lastPathComponent == targetFileName {
                return url
            }
            if url.lastPathComponent.hasSuffix(".SwiftFileList"), fallback == nil {
                fallback = url
            }
        }
        return fallback
    }

    private static func ensureAgentHost(
        appURL: URL,
        bundleID: String,
        udid: String,
        sdkPath: String,
        swiftcPath: String,
        clangPath: String,
        targetTriple: String
    ) async throws {
        let agentDir = workDir.appendingPathComponent("agent", isDirectory: true)
        try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)

        let swiftSrcURL = agentDir.appendingPathComponent("QuillSliceAgent.swift")
        let cSrcURL = agentDir.appendingPathComponent("QuillSliceAgentInit.c")
        let swiftObjURL = agentDir.appendingPathComponent("QuillSliceAgent.o")
        let cObjURL = agentDir.appendingPathComponent("QuillSliceAgentInit.o")
        let agentDylibURL = agentDir.appendingPathComponent("QuillSliceAgent.dylib")
        let versionURL = agentDir.appendingPathComponent("agent-version.txt")

        let installedVersion = (try? String(contentsOf: versionURL, encoding: .utf8)) ?? ""
        if !FileManager.default.fileExists(atPath: agentDylibURL.path) || installedVersion != agentVersion {
            try agentSwiftSource.write(to: swiftSrcURL, atomically: true, encoding: .utf8)
            try agentCInitSource.write(to: cSrcURL, atomically: true, encoding: .utf8)
            let frontendPath = URL(fileURLWithPath: swiftcPath)
                .deletingLastPathComponent()
                .appendingPathComponent("swift-frontend")
                .path
            let swiftLibDir = URL(fileURLWithPath: swiftcPath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("lib/swift/iphonesimulator")
                .path
            let cacheURL = workDir.appendingPathComponent("module-cache", isDirectory: true)
            try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)

            try await runProcess(
                frontendPath,
                arguments: [
                    "-emit-object", swiftSrcURL.path,
                    "-o", swiftObjURL.path,
                    "-sdk", sdkPath,
                    "-target", targetTriple,
                    "-module-name", "QuillSliceAgent",
                    "-module-cache-path", cacheURL.path,
                    "-parse-as-library",
                    "-O"
                ]
            )
            try await runProcess(
                clangPath,
                arguments: [
                    "-c", cSrcURL.path,
                    "-o", cObjURL.path,
                    "-isysroot", sdkPath,
                    "-target", targetTriple
                ]
            )
            try await runProcess(
                clangPath,
                arguments: [
                    "-dynamiclib",
                    swiftObjURL.path,
                    cObjURL.path,
                    "-o", agentDylibURL.path,
                    "-isysroot", sdkPath,
                    "-target", targetTriple,
                    "-L", swiftLibDir,
                    "-Xlinker", "-rpath",
                    "-Xlinker", "/usr/lib/swift"
                ]
            )
            _ = try? await runProcess("/usr/bin/codesign", arguments: ["--force", "--sign", "-", agentDylibURL.path])
            try? agentVersion.write(to: versionURL, atomically: true, encoding: .utf8)
        }

        let installKey = "\(udid)|\(bundleID)"
        let appMtime = fileModificationDate(appURL.appendingPathComponent("Info.plist")) ?? .distantPast
        let needsInstall = cacheLock.withLock { installedApps[installKey] != appMtime }
        if needsInstall {
            _ = try await runProcess("/usr/bin/xcrun", arguments: ["simctl", "install", udid, appURL.path])
            cacheLock.withLock { installedApps[installKey] = appMtime }
        }
        _ = try? await runProcess("/usr/bin/xcrun", arguments: ["simctl", "terminate", udid, bundleID])
        _ = try await runProcess(
            "/usr/bin/xcrun",
            arguments: ["simctl", "launch", udid, bundleID],
            extraEnv: ["SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": agentDylibURL.path]
        )

        for _ in 0..<80 {
            if isHostListening() { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw SliceError.hostTimedOut
    }

    static func detectSliceTarget(in source: String) -> SliceTargetInfo? {
        let vcPattern = #"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([^{]*)"#
        guard let regex = try? NSRegularExpression(pattern: vcPattern) else { return nil }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let matches = regex.matches(in: source, range: range)
        for match in matches {
            guard let nameRange = Range(match.range(at: 1), in: source),
                  let inheritRange = Range(match.range(at: 2), in: source) else { continue }
            let className = String(source[nameRange])
            let inherits = String(source[inheritRange])
            let isVC = className.hasSuffix("ViewController")
                || inherits.contains("ViewController")
                || inherits.contains("UINavigationController")
                || inherits.contains("UITableViewController")
                || inherits.contains("UICollectionViewController")
            let isView = !isVC && (className.hasSuffix("View") || inherits.contains("UIView"))
            guard isVC || isView else { continue }

            let initInfo = detectSingleArgInit(in: source)
            return SliceTargetInfo(
                className: className,
                initParamLabel: initInfo?.label,
                initParamType: initInfo?.type,
                isLikelyView: isView
            )
        }
        return nil
    }

    static func detectClassName(in source: String) -> String? {
        detectSliceTarget(in: source)?.className
    }

    private static func detectSingleArgInit(in source: String) -> (label: String, type: String)? {
        let pattern = #"\b(?:override\s+)?init\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        guard let match = regex.firstMatch(in: source, range: range),
              let labelRange = Range(match.range(at: 1), in: source),
              let typeRange = Range(match.range(at: 2), in: source) else { return nil }
        let typeName = String(source[typeRange])
        guard typeName != "NSCoder" else { return nil }
        return (String(source[labelRange]), typeName)
    }

    private static func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    private static func simulatorSDKPath() async throws -> String {
        if let cached = cacheLock.withLock({ cachedSDKPath }) {
            return cached
        }
        let output = try await runProcess(
            "/usr/bin/xcrun",
            arguments: ["--sdk", "iphonesimulator", "--show-sdk-path"]
        )
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            throw SliceError.commandFailed("Could not locate iPhoneSimulator SDK.")
        }
        cacheLock.withLock { cachedSDKPath = path }
        return path
    }

    private static func resolvedSwiftcPath() async throws -> String {
        if let cached = cacheLock.withLock({ cachedSwiftcPath }) {
            return cached
        }
        let output = try await runProcess(
            "/usr/bin/xcrun",
            arguments: ["-sdk", "iphonesimulator", "-f", "swiftc"]
        )
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            throw SliceError.commandFailed("Could not locate swiftc.")
        }
        cacheLock.withLock { cachedSwiftcPath = path }
        return path
    }

    private static func resolvedClangPath() async throws -> String {
        if let cached = cacheLock.withLock({ cachedClangPath }) {
            return cached
        }
        let output = try await runProcess(
            "/usr/bin/xcrun",
            arguments: ["-sdk", "iphonesimulator", "-f", "clang"]
        )
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            throw SliceError.commandFailed("Could not locate clang.")
        }
        cacheLock.withLock { cachedClangPath = path }
        return path
    }

    private static func resolvedLdPath() async throws -> String {
        if let cached = cacheLock.withLock({ cachedLdPath }) {
            return cached
        }
        let output = try await runProcess(
            "/usr/bin/xcrun",
            arguments: ["-sdk", "iphonesimulator", "-f", "ld"]
        )
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            throw SliceError.commandFailed("Could not locate ld.")
        }
        cacheLock.withLock { cachedLdPath = path }
        return path
    }

    private static func currentArch() -> String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    private static func buildAndLaunchHost(sdkPath: String, swiftcPath: String, target: String) async throws {
        let hostDir = workDir.appendingPathComponent("host-src", isDirectory: true)
        let appBundle = workDir.appendingPathComponent("QuillSliceHost.app", isDirectory: true)
        try FileManager.default.createDirectory(at: hostDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)

        let sourceURL = hostDir.appendingPathComponent("AppDelegate.swift")
        let plistURL = appBundle.appendingPathComponent("Info.plist")
        let binaryURL = appBundle.appendingPathComponent("QuillSliceHost")
        let versionURL = appBundle.appendingPathComponent("host-version.txt")

        let installedVersion = (try? String(contentsOf: versionURL, encoding: .utf8)) ?? ""
        if !FileManager.default.fileExists(atPath: binaryURL.path) || installedVersion != hostVersion {
            try hostSource.write(to: sourceURL, atomically: true, encoding: .utf8)
            try hostInfoPlist.write(to: plistURL, atomically: true, encoding: .utf8)
            try await runProcess(
                swiftcPath,
                arguments: [
                    "-sdk", sdkPath,
                    "-target", target,
                    "-module-name", "QuillSliceHost",
                    "-parse-as-library",
                    "-O",
                    sourceURL.path,
                    "-o", binaryURL.path
                ]
            )
            _ = try? await runProcess("/usr/bin/codesign", arguments: ["--force", "--sign", "-", appBundle.path])
            try? hostVersion.write(to: versionURL, atomically: true, encoding: .utf8)
        }

        _ = try await runProcess("/usr/bin/xcrun", arguments: ["simctl", "install", "booted", appBundle.path])
        _ = try? await runProcess("/usr/bin/xcrun", arguments: ["simctl", "terminate", "booted", hostBundleID])
        _ = try await runProcess("/usr/bin/xcrun", arguments: ["simctl", "launch", "booted", hostBundleID])

        for _ in 0..<80 {
            if isHostListening() { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw SliceError.hostTimedOut
    }

    private static func isHostListening() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private struct SliceHostResponse: Decodable {
        let ok: Bool
        let className: String?
        let kind: String?
        let bundleID: String?
        let loadMs: Double?
        let dlopenMs: Double?
        let previewPath: String?
        let error: String?
    }

    private static func sendSliceRequest(
        dylibPath: String,
        className: String,
        entrySymbol: String?,
        wrapInNav: Bool,
        expectedBundleID: String
    ) throws -> SliceHostResponse {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SliceError.commandFailed("Could not create TCP socket for slice host.")
        }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 20, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            throw SliceError.commandFailed("Could not connect to QuillSlice host on 127.0.0.1:\(port).")
        }

        var body: [String: Any] = [
            "dylibPath": dylibPath,
            "className": className,
            "wrapInNav": wrapInNav,
            "expectedBundleID": expectedBundleID
        ]
        if let entrySymbol {
            body["entrySymbol"] = entrySymbol
        }
        var payload = try JSONSerialization.data(withJSONObject: body)
        payload.append(0x0A)
        try payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let count = write(fd, base.advanced(by: written), raw.count - written)
                guard count > 0 else {
                    throw SliceError.commandFailed("Failed sending request to QuillSlice host.")
                }
                written += count
            }
        }

        var responseData = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !responseData.contains(0x0A) {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                let err = errno
                throw SliceError.hostRejected("QuillSlice host read failed: \(String(cString: strerror(err)))")
            }
            if count == 0 { break }
            responseData.append(buffer, count: count)
        }
        let line = responseData.split(separator: 0x0A, maxSplits: 1).first.map(Data.init) ?? responseData
        guard !line.isEmpty else {
            throw SliceError.hostRejected("QuillSlice host closed the connection without responding.")
        }
        return try JSONDecoder().decode(SliceHostResponse.self, from: line)
    }

    @discardableResult
    private static func runProcess(
        _ launchPath: String,
        arguments: [String],
        cwd: URL? = nil,
        extraEnv: [String: String]? = nil
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: launchPath)
            process.arguments = arguments
            if let cwd {
                process.currentDirectoryURL = cwd
            }
            if let extraEnv {
                var env = ProcessInfo.processInfo.environment
                for (key, value) in extraEnv {
                    env[key] = value
                }
                process.environment = env
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()
            let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            let stdout = String(decoding: outData, as: UTF8.self)
            let stderr = String(decoding: errData, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                let details = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                let outDetails = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                let message = !details.isEmpty ? details : (!outDetails.isEmpty ? outDetails : "Command failed: \(launchPath)")
                throw SliceError.commandFailed(message)
            }
            return stdout
        }.value
    }

    private static let agentCInitSource = """
    extern void quill_slice_agent_start(void);
    __attribute__((constructor))
    static void quill_slice_agent_ctor(void) {
        quill_slice_agent_start();
    }
    """

    private static let agentSwiftSource = """
    import Darwin
    import Foundation
    import UIKit

    private var retainedAgentServer: AgentServer?
    private var retainedOriginalRoot: UIViewController?
    private var retainedSceneDelegate: AnyObject?
    private var agentServerStarted = false
    private var agentObservers: [NSObjectProtocol] = []

    private func startAgentServerIfNeeded() {
        guard !agentServerStarted else { return }
        agentServerStarted = true
        for token in agentObservers {
            NotificationCenter.default.removeObserver(token)
        }
        agentObservers.removeAll()
        let server = AgentServer(port: 47321) { request in
            handleAgentSlice(request)
        }
        retainedAgentServer = server
        server.start()
    }

    @_cdecl("quill_slice_agent_start")
    public func quill_slice_agent_start() {
        let launchObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didFinishLaunchingNotification,
            object: nil,
            queue: .main
        ) { _ in
            startAgentServerIfNeeded()
        }
        let activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            startAgentServerIfNeeded()
        }
        agentObservers = [launchObserver, activeObserver]
    }

    private func handleAgentSlice(_ request: AgentRequest) -> AgentResponse {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if let expected = request.expectedBundleID, expected != bundleID {
            return AgentResponse(ok: false, bundleID: bundleID, error: "Wrong host bundle: \\(bundleID)")
        }
        let started = CFAbsoluteTimeGetCurrent()
        guard FileManager.default.fileExists(atPath: request.dylibPath) else {
            return AgentResponse(ok: false, bundleID: bundleID, error: "Dylib not found: \\(request.dylibPath)")
        }
        guard let handle = dlopen(request.dylibPath, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
            return AgentResponse(ok: false, bundleID: bundleID, error: "dlopen failed: \\(reason)")
        }
        let afterDlopen = CFAbsoluteTimeGetCurrent()

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return AgentResponse(ok: false, bundleID: bundleID, error: "RETRY_NO_WINDOW")
        }

        if retainedOriginalRoot == nil {
            retainedOriginalRoot = window.rootViewController
        }
        if retainedSceneDelegate == nil, let delegate = scene.delegate {
            retainedSceneDelegate = delegate as AnyObject
        }

        var targetVC: UIViewController?
        if let symbol = request.entrySymbol,
           let rawSymbol = dlsym(handle, symbol) {
            typealias Factory = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
            let factory = unsafeBitCast(rawSymbol, to: Factory.self)
            let delegatePtr = retainedSceneDelegate.map { Unmanaged.passUnretained($0).toOpaque() }
            let rootPtr = retainedOriginalRoot.map { Unmanaged.passUnretained($0).toOpaque() }
            if let returned = factory(delegatePtr, rootPtr) {
                targetVC = Unmanaged<UIViewController>.fromOpaque(returned).takeRetainedValue()
            }
        } else if let resolved = NSClassFromString(request.className) as? UIViewController.Type {
            let vc = resolved.init()
            targetVC = (request.wrapInNav == true) ? UINavigationController(rootViewController: vc) : vc
        }

        guard let finalVC = targetVC else {
            return AgentResponse(ok: false, bundleID: bundleID, error: "Failed to instantiate \\(request.className).")
        }

        window.rootViewController = finalVC
        window.makeKeyAndVisible()
        let finished = CFAbsoluteTimeGetCurrent()

        func ms(_ from: CFAbsoluteTime, _ to: CFAbsoluteTime) -> Double {
            ((to - from) * 10000).rounded() / 10
        }

        return AgentResponse(
            ok: true,
            className: request.className,
            kind: "UIViewController",
            bundleID: bundleID,
            loadMs: ms(started, finished),
            dlopenMs: ms(started, afterDlopen),
            previewPath: nil
        )
    }

    private struct AgentRequest: Decodable {
        let dylibPath: String
        let className: String
        let entrySymbol: String?
        let wrapInNav: Bool?
        let expectedBundleID: String?
    }

    private struct AgentResponse: Encodable {
        let ok: Bool
        var className: String?
        var kind: String?
        var bundleID: String?
        var loadMs: Double?
        var dlopenMs: Double?
        var previewPath: String?
        var error: String?
    }

    private final class AgentServer {
        private let port: UInt16
        private let handler: (AgentRequest) -> AgentResponse
        private var listenFD: Int32 = -1

        init(port: UInt16, handler: @escaping (AgentRequest) -> AgentResponse) {
            self.port = port
            self.handler = handler
        }

        func start() {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return }

            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, listen(fd, 8) == 0 else {
                close(fd)
                return
            }
            listenFD = fd

            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                self?.acceptLoop()
            }
        }

        private func acceptLoop() {
            while listenFD >= 0 {
                let clientFD = accept(listenFD, nil, nil)
                if clientFD < 0 { continue }
                defer { close(clientFD) }

                var noSigPipe: Int32 = 1
                _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

                var clientTimeout = timeval(tv_sec: 10, tv_usec: 0)
                _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &clientTimeout, socklen_t(MemoryLayout<timeval>.size))

                var buffer = [UInt8](repeating: 0, count: 65536)
                var data = Data()
                while !data.contains(0x0A) {
                    let count = read(clientFD, &buffer, buffer.count)
                    if count <= 0 { break }
                    data.append(buffer, count: count)
                }
                guard !data.isEmpty else { continue }

                let line = data.split(separator: 0x0A, maxSplits: 1).first.map(Data.init) ?? data
                let response: AgentResponse
                do {
                    let request = try JSONDecoder().decode(AgentRequest.self, from: line)
                    response = DispatchQueue.main.sync { self.handler(request) }
                } catch {
                    response = AgentResponse(ok: false, error: "Invalid request: \\(error.localizedDescription)")
                }

                if var payload = try? JSONEncoder().encode(response) {
                    payload.append(0x0A)
                    payload.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        _ = write(clientFD, base, raw.count)
                    }
                }
            }
        }
    }
    """

    private static let hostInfoPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>CFBundleDevelopmentRegion</key>
        <string>en</string>
        <key>CFBundleExecutable</key>
        <string>QuillSliceHost</string>
        <key>CFBundleIdentifier</key>
        <string>app.quill.QuillSliceHost</string>
        <key>CFBundleInfoDictionaryVersion</key>
        <string>6.0</string>
        <key>CFBundleName</key>
        <string>QuillSliceHost</string>
        <key>CFBundlePackageType</key>
        <string>APPL</string>
        <key>CFBundleShortVersionString</key>
        <string>0.1</string>
        <key>CFBundleVersion</key>
        <string>1</string>
        <key>LSRequiresIPhoneOS</key>
        <true/>
        <key>UILaunchScreen</key>
        <dict/>
        <key>UIApplicationSceneManifest</key>
        <dict>
            <key>UIApplicationSupportsMultipleScenes</key>
            <false/>
            <key>UISceneConfigurations</key>
            <dict>
                <key>UIWindowSceneSessionRoleApplication</key>
                <array>
                    <dict>
                        <key>UISceneConfigurationName</key>
                        <string>Default Configuration</string>
                        <key>UISceneDelegateClassName</key>
                        <string>QuillSliceHost.SceneDelegate</string>
                    </dict>
                </array>
            </dict>
        </dict>
        <key>UIRequiredDeviceCapabilities</key>
        <array>
            <string>arm64</string>
        </array>
        <key>UISupportedInterfaceOrientations</key>
        <array>
            <string>UIInterfaceOrientationPortrait</string>
            <string>UIInterfaceOrientationLandscapeLeft</string>
            <string>UIInterfaceOrientationLandscapeRight</string>
        </array>
    </dict>
    </plist>
    """

    private static let hostSource = """
    import Darwin
    import UIKit

    @main
    final class AppDelegate: UIResponder, UIApplicationDelegate {
        func application(
            _ application: UIApplication,
            didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
        ) -> Bool {
            true
        }

        func application(
            _ application: UIApplication,
            configurationForConnecting connectingSceneSession: UISceneSession,
            options: UIScene.ConnectionOptions
        ) -> UISceneConfiguration {
            let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
            config.delegateClass = SceneDelegate.self
            return config
        }
    }

    final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
        var window: UIWindow?
        private var server: SliceServer?

        func scene(
            _ scene: UIScene,
            willConnectTo session: UISceneSession,
            options connectionOptions: UIScene.ConnectionOptions
        ) {
            guard let windowScene = scene as? UIWindowScene else { return }

            let window = UIWindow(windowScene: windowScene)
            window.rootViewController = WaitingViewController()
            window.makeKeyAndVisible()
            self.window = window

            let server = SliceServer(port: 47321) { [weak self] request in
                self?.loadSlice(request) ?? SliceResponse(ok: false, error: "Host deallocated.")
            }
            server.start()
            self.server = server
        }

        private func loadSlice(_ request: SliceRequest) -> SliceResponse {
            let started = CFAbsoluteTimeGetCurrent()

            guard FileManager.default.fileExists(atPath: request.dylibPath) else {
                return SliceResponse(ok: false, error: "Dylib not found: \\(request.dylibPath)")
            }

            let afterCopy = CFAbsoluteTimeGetCurrent()

            guard let handle = dlopen(request.dylibPath, RTLD_NOW | RTLD_LOCAL) else {
                let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
                return SliceResponse(ok: false, error: "dlopen failed: \\(reason)")
            }
            _ = handle
            let afterDlopen = CFAbsoluteTimeGetCurrent()

            guard let resolved = NSClassFromString(request.className) else {
                return SliceResponse(
                    ok: false,
                    error: "Class '\\(request.className)' not found. Ensure it inherits from UIViewController or UIView."
                )
            }

            let targetVC: UIViewController
            let kind: String

            if let vcType = resolved as? UIViewController.Type {
                targetVC = vcType.init()
                kind = "UIViewController"
            } else if let viewType = resolved as? UIView.Type {
                let wrapper = UIViewController()
                wrapper.view.backgroundColor = .systemBackground
                let sliceView = viewType.init(frame: .zero)
                sliceView.translatesAutoresizingMaskIntoConstraints = false
                wrapper.view.addSubview(sliceView)
                NSLayoutConstraint.activate([
                    sliceView.leadingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.leadingAnchor),
                    sliceView.trailingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.trailingAnchor),
                    sliceView.topAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.topAnchor),
                    sliceView.bottomAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.bottomAnchor)
                ])
                targetVC = wrapper
                kind = "UIView"
            } else {
                return SliceResponse(
                    ok: false,
                    error: "Class '\\(request.className)' is neither a UIViewController nor a UIView."
                )
            }

            let root: UIViewController = (request.wrapInNav == true)
                ? UINavigationController(rootViewController: targetVC)
                : targetVC

            window?.rootViewController = root
            window?.makeKeyAndVisible()
            let finished = CFAbsoluteTimeGetCurrent()

            func ms(_ from: CFAbsoluteTime, _ to: CFAbsoluteTime) -> Double {
                ((to - from) * 10000).rounded() / 10
            }

            return SliceResponse(
                ok: true,
                className: NSStringFromClass(resolved),
                kind: kind,
                bundleID: Bundle.main.bundleIdentifier,
                loadMs: ms(started, finished),
                dlopenMs: ms(afterCopy, afterDlopen),
                previewPath: nil
            )
        }
    }

    private final class WaitingViewController: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground

            let titleLabel = UILabel()
            titleLabel.text = "Quill Slice Host"
            titleLabel.font = .preferredFont(forTextStyle: .title2)
            titleLabel.textAlignment = .center

            let subtitleLabel = UILabel()
            subtitleLabel.text = "Listening on 127.0.0.1:47321\\nClick Slice in Quill to hot-load a UIKit file."
            subtitleLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            subtitleLabel.textColor = .secondaryLabel
            subtitleLabel.numberOfLines = 0
            subtitleLabel.textAlignment = .center

            let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
            stack.axis = .vertical
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false

            view.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
            ])
        }
    }

    private struct SliceRequest: Decodable {
        let dylibPath: String
        let className: String
        let wrapInNav: Bool?
    }

    private struct SliceResponse: Encodable {
        let ok: Bool
        var className: String?
        var kind: String?
        var bundleID: String?
        var loadMs: Double?
        var dlopenMs: Double?
        var previewPath: String?
        var error: String?
    }

    private final class SliceServer {
        private let port: UInt16
        private let handler: (SliceRequest) -> SliceResponse
        private var listenFD: Int32 = -1

        init(port: UInt16, handler: @escaping (SliceRequest) -> SliceResponse) {
            self.port = port
            self.handler = handler
        }

        func start() {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return }

            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, listen(fd, 8) == 0 else {
                close(fd)
                return
            }
            listenFD = fd

            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                self?.acceptLoop()
            }
        }

        private func acceptLoop() {
            while listenFD >= 0 {
                let clientFD = accept(listenFD, nil, nil)
                if clientFD < 0 { continue }
                defer { close(clientFD) }

                var clientTimeout = timeval(tv_sec: 2, tv_usec: 0)
                _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &clientTimeout, socklen_t(MemoryLayout<timeval>.size))

                var buffer = [UInt8](repeating: 0, count: 65536)
                var data = Data()
                while !data.contains(0x0A) {
                    let count = read(clientFD, &buffer, buffer.count)
                    if count <= 0 { break }
                    data.append(buffer, count: count)
                }
                guard !data.isEmpty else { continue }

                let line = data.split(separator: 0x0A, maxSplits: 1).first.map(Data.init) ?? data
                let response: SliceResponse
                do {
                    let request = try JSONDecoder().decode(SliceRequest.self, from: line)
                    response = DispatchQueue.main.sync { self.handler(request) }
                } catch {
                    response = SliceResponse(ok: false, error: "Invalid request: \\(error.localizedDescription)")
                }

                if var payload = try? JSONEncoder().encode(response) {
                    payload.append(0x0A)
                    payload.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        _ = write(clientFD, base, raw.count)
                    }
                }
            }
        }
    }
    """
}
