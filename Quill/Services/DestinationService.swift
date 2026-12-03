import Foundation

public struct DestinationService: Sendable {
    public init() {}

    public func destinations() async throws -> [Destination] {
        let simulators = try await simulators()
        let devices = await physicalDevices()
        return simulators + devices
    }

    private struct Runtime: Sendable {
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
                guard Self.isIOSDeviceType(entry.deviceTypeIdentifier) else { return nil }
                return Destination(
                    id: entry.udid,
                    name: entry.name,
                    kind: .simulator,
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

    private static func isIOSDeviceType(_ identifier: String?) -> Bool {
        guard let identifier else { return true }
        return identifier.contains("iPhone") || identifier.contains("iPad") || identifier.contains("iPod")
    }

    private static func runtime(for key: String) -> Runtime {
        let trimmed = key.hasPrefix("com.apple.CoreSimulator.SimRuntime.")
            ? String(key.dropFirst("com.apple.CoreSimulator.SimRuntime.".count))
            : key
        guard trimmed.localizedCaseInsensitiveContains("iOS") else {
            return Runtime(identifier: key, osVersion: "", order: [])
        }
        let parts = trimmed.split(separator: "-")
        let name = parts.first.map(String.init) ?? ""
        guard name.hasPrefix("iOS") else {
            return Runtime(identifier: key, osVersion: "", order: [])
        }

        let versionDigits = parts.dropFirst().filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        let osVersion = versionDigits.isEmpty
            ? name.replacingOccurrences(of: "iOS", with: "")
            : versionDigits.joined(separator: ".")
        return Runtime(identifier: key, osVersion: osVersion, order: versionDigits.compactMap { Int($0) })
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
                }
                struct Os: Decodable {
                    let versionNumber: String?
                }
                struct Connection: Decodable {
                    let transportType: String?
                }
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
            let platform = hardware?.deviceType ?? hardware?.platform ?? ""
            if !platform.isEmpty, !platform.localizedCaseInsensitiveContains("iOS") {
                return nil
            }
            guard let identifier = entry.device?.identifier ?? entry.identifier ?? hardware?.udid else {
                return nil
            }
            let name = entry.name ?? hardware?.udid ?? identifier
            let osVersion = entry.osVersionNumber
                ?? entry.device?.osVersionNumber
                ?? entry.deviceProperties?.osVersionNumber
                ?? entry.deviceProperties?.operatingSystemVersion?.versionNumber
                ?? ""
            return Destination(
                id: identifier,
                name: name,
                kind: .device,
                osVersion: osVersion,
                isBooted: true
            )
        }
    }
}
