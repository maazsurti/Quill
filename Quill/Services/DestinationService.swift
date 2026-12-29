import Foundation

public struct DestinationService: Sendable {
    public init() {}

    public func destinations(for container: XcodeContainer, scheme: String) async -> [Destination] {
        let schemeKind = await SchemeIconService.kinds(for: container, schemeNames: [scheme])[scheme]
        let output = await showDestinations(container: container, scheme: scheme)
        let list: [Destination]
        if let output {
            list = DestinationParser.parse(output, booted: await bootedSimulators())
        } else {
            list = await fallbackDestinations()
        }
        return Self.seeded(list, isMacOS: schemeKind?.isMacOS == true)
    }

    func quickDestinations(platform: Destination.Platform?) async -> [Destination] {
        if platform == .macOS {
            return Self.seeded([], isMacOS: true)
        }
        let disk = diskSimulators()
        let simulators = disk.isEmpty ? ((try? await simulators()) ?? []) : disk
        guard let platform else { return simulators }
        return simulators.filter { $0.platform == platform }
    }

    private func diskSimulators() -> [Destination] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [(Destination, Date)] = []
        for entry in entries {
            let plistURL = entry.appendingPathComponent("device.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let udid = plist["UDID"] as? String,
                  let name = plist["name"] as? String,
                  let runtimeKey = plist["runtime"] as? String,
                  (plist["isDeleted"] as? Bool) != true
            else { continue }
            let runtime = Self.runtime(for: runtimeKey)
            guard !runtime.osVersion.isEmpty,
                  Self.supportsPlatform(runtime.platform, deviceType: plist["deviceType"] as? String)
            else { continue }
            let destination = Destination(
                id: udid,
                name: name,
                kind: .simulator,
                platform: runtime.platform,
                osVersion: runtime.osVersion,
                isBooted: (plist["state"] as? Int) == 3
            )
            let used = plist["lastUsedAt"] as? Date ?? .distantPast
            result.append((destination, used))
        }
        return result.sorted { lhs, rhs in
            if lhs.0.isBooted != rhs.0.isBooted { return lhs.0.isBooted }
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
        }.map(\.0)
    }

    static func seeded(_ destinations: [Destination], isMacOS: Bool) -> [Destination] {
        guard isMacOS else { return destinations }
        guard destinations.contains(where: { $0.kind == .macOS }) == false else { return destinations }
        let myMac = Destination(
            id: "my-mac",
            name: "My Mac",
            kind: .macOS,
            platform: .macOS,
            osVersion: "",
            isBooted: true
        )
        return DestinationParser.sorted(destinations + [myMac])
    }

    private func showDestinations(container: XcodeContainer, scheme: String) async -> String? {
        let command = ProcessCommand(
            Constants.xcodebuild,
            ["-showdestinations", "-scheme", scheme] + container.xcodebuildArguments,
            in: container.workingDirectory ?? container.url.deletingLastPathComponent()
        )
        let (stream, handle) = ProcessService().stream(command)
        let timeout = Task {
            guard (try? await Task.sleep(for: Constants.timeout)) != nil else { return }
            handle.cancel()
        }
        var lines: [String] = []
        var status: Int32 = -1
        for await event in stream {
            if Task.isCancelled {
                handle.cancel()
                break
            }
            switch event {
            case .lines(let batch):
                lines.append(contentsOf: batch)
            case .exit(let code):
                status = code
            }
        }
        timeout.cancel()
        guard status == 0 else { return nil }
        return lines.joined(separator: "\n")
    }

    func bootedSimulators() async -> Set<String> {
        guard let output = try? await ProcessService().stdout(
            ProcessCommand(Constants.simctl, ["list", "devices", "booted", "-j"])
        ),
            let data = SchemeService.jsonPayload(from: output),
            let payload = try? JSONDecoder().decode(SimctlPayload.self, from: data)
        else { return [] }
        return Set(payload.devices.values.flatMap { $0 }.map(\.udid))
    }

    func fallbackDestinations() async -> [Destination] {
        let simulators = (try? await simulators()) ?? []
        let devices = await physicalDevices()
        return simulators + devices
    }

    private struct Runtime: Sendable {
        let platform: Destination.Platform
        let identifier: String
        let osVersion: String
        let order: [Int]
    }

    private struct SimctlPayload: Decodable {
        struct DeviceEntry: Decodable {
            let udid: String
            let name: String
            let state: String
            let isAvailable: Bool?
            let deviceTypeIdentifier: String?
        }
        let devices: [String: [DeviceEntry]]
    }

    func simulators() async throws -> [Destination] {
        let output = try await ProcessService().stdout(
            ProcessCommand("simctl", ["list", "devices", "available", "-j"])
        )
        guard let data = SchemeService.jsonPayload(from: output) else { return [] }
        let payload = try JSONDecoder().decode(SimctlPayload.self, from: data)

        let runtimes: [String: Runtime] = payload.devices.keys.reduce(into: [:]) { result, key in
            result[key] = Self.runtime(for: key)
        }

        let grouped = payload.devices.compactMap { key, entries -> (Runtime, [Destination])? in
            guard let runtime = runtimes[key], !runtime.osVersion.isEmpty else { return nil }
            let mapped = entries.compactMap { entry -> Destination? in
                guard entry.isAvailable != false else { return nil }
                guard Self.supportsPlatform(runtime.platform, deviceType: entry.deviceTypeIdentifier) else {
                    return nil
                }
                return Destination(
                    id: entry.udid,
                    name: entry.name,
                    kind: .simulator,
                    platform: runtime.platform,
                    osVersion: runtime.osVersion,
                    isBooted: entry.state.lowercased() == "booted"
                )
            }
            return mapped.isEmpty ? nil : (runtime, mapped)
        }

        let ordered = grouped.sorted { lhs, rhs in
            if lhs.0.order != rhs.0.order {
                return lhs.0.order.lexicographicallyPrecedes(rhs.0.order) == false
            }
            return lhs.0.identifier > rhs.0.identifier
        }

        return ordered.flatMap { pair in
            pair.1.sorted { lhs, rhs in
                if lhs.isBooted != rhs.isBooted { return lhs.isBooted }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    private static func supportsPlatform(_ platform: Destination.Platform, deviceType: String?) -> Bool {
        switch platform {
        case .iOS:
            guard let deviceType else { return true }
            return deviceType.contains("iPhone") || deviceType.contains("iPad") || deviceType.contains("iPod")
        case .watchOS, .tvOS, .visionOS:
            return true
        case .macOS:
            return false
        }
    }

    private static func runtime(for key: String) -> Runtime {
        let trimmed = key.hasPrefix("com.apple.CoreSimulator.SimRuntime.")
            ? String(key.dropFirst("com.apple.CoreSimulator.SimRuntime.".count))
            : key
        let platformName = trimmed.split(separator: "-").first.map(String.init) ?? ""
        guard let platform = Destination.Platform(name: platformName) else {
            return Runtime(platform: .iOS, identifier: key, osVersion: "", order: [])
        }
        let parts = trimmed.split(separator: "-")
        let versionDigits = parts.dropFirst().filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        let osVersion = versionDigits.joined(separator: ".")
        return Runtime(
            platform: platform,
            identifier: key,
            osVersion: osVersion,
            order: versionDigits.compactMap { Int($0) }
        )
    }

    private struct DevicectlPayload: Decodable {
        struct Result: Decodable {
            let devices: [Entry]?
        }
        struct Entry: Decodable {
            struct Properties: Decodable {
                struct Hardware: Decodable {
                    let udid: String?
                    let platform: String?
                    let deviceType: String?
                    let reality: String?
                }
                struct Os: Decodable {
                    let versionNumber: String?
                }
                struct Connection: Decodable {
                    let transportType: String?
                }
                let name: String?
                let hardwareProperties: Hardware?
                let osVersionNumber: String?
                let operatingSystemVersion: Os?
                let connectionProperties: Connection?
            }
            struct Device: Decodable {
                let identifier: String?
                let connectionType: String?
                let transportType: String?
                let osVersionNumber: String?
            }
            let identifier: String?
            let visibilityClass: String?
            let deviceProperties: Properties?
            let hardwareProperties: Properties.Hardware?
            let connectionProperties: Properties.Connection?
            let osVersionNumber: String?
            let device: Device?
            let name: String?
        }
        let result: Result?
    }

    func physicalDevices() async -> [Destination] {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: temp) }

        do {
            _ = try await ProcessService().check(
                ProcessCommand("devicectl", [
                    "list", "devices",
                    "--json-output", temp.path,
                ])
            )
        } catch {
            return []
        }

        guard let data = try? Data(contentsOf: temp),
              let payload = try? JSONDecoder().decode(DevicectlPayload.self, from: data),
              let entries = payload.result?.devices
        else { return [] }

        return entries.compactMap { entry -> Destination? in
            let hardware = entry.deviceProperties?.hardwareProperties ?? entry.hardwareProperties
            if hardware?.reality?.lowercased() == "simulated"
                || entry.visibilityClass?.lowercased() == "simulators" {
                return nil
            }
            let platformName = hardware?.deviceType ?? hardware?.platform ?? ""
            let platform = Destination.Platform(name: platformName) ?? .iOS
            guard let identifier = entry.device?.identifier ?? entry.identifier ?? hardware?.udid else {
                return nil
            }
            let name = entry.deviceProperties?.name ?? entry.name ?? hardware?.udid ?? identifier
            let osVersion = entry.osVersionNumber
                ?? entry.device?.osVersionNumber
                ?? entry.deviceProperties?.osVersionNumber
                ?? entry.deviceProperties?.operatingSystemVersion?.versionNumber
                ?? ""
            return Destination(
                id: identifier,
                name: name,
                kind: .device,
                platform: platform,
                osVersion: osVersion,
                isBooted: true
            )
        }
    }
}

private enum Constants {
    static let xcodebuild = "xcodebuild"
    static let simctl = "simctl"
    static let timeout: Duration = .seconds(20)
}
