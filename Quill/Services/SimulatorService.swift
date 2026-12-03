import Foundation

public struct SimulatorError: Error, LocalizedError, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

public struct SimulatorService: Sendable {
    public init() {}

    public func catalog() async throws -> SimulatorCatalog {
        let output = try await run(["list", "-j", "devices", "devicetypes", "runtimes"])
        guard let data = SchemeService.jsonPayload(from: output) else {
            throw SimulatorError("The simulator list could not be read.")
        }

        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw SimulatorError("The simulator list could not be read.")
        }

        let deviceTypes = payload.devicetypes.map {
            SimulatorDeviceType(
                identifier: $0.identifier,
                name: $0.name,
                productFamily: $0.productFamily ?? "",
                bundlePath: $0.bundlePath ?? ""
            )
        }

        let runtimes = payload.runtimes.map {
            SimulatorRuntime(
                identifier: $0.identifier,
                name: $0.name,
                version: $0.version,
                buildVersion: $0.buildversion ?? "",
                platform: $0.platform ?? "",
                isAvailable: $0.isAvailable ?? true,
                supportedDeviceTypes: ($0.supportedDeviceTypes ?? []).map(\.identifier)
            )
        }

        let devices = payload.devices.flatMap { runtimeIdentifier, entries in
            entries.map {
                Simulator(
                    id: $0.udid,
                    name: $0.name,
                    state: $0.state,
                    deviceTypeIdentifier: $0.deviceTypeIdentifier ?? "",
                    runtimeIdentifier: runtimeIdentifier,
                    dataPath: $0.dataPath ?? "",
                    isAvailable: $0.isAvailable ?? true
                )
            }
        }

        return SimulatorCatalog(devices: devices, deviceTypes: deviceTypes, runtimes: runtimes)
    }

    public func create(name: String, deviceType: String, runtime: String) async throws -> String {
        let output = try await run(["create", name, deviceType, runtime])
        let udid = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard udid.isEmpty == false else {
            throw SimulatorError("The simulator was created without an identifier.")
        }
        return udid
    }

    public func rename(udid: String, name: String) async throws {
        _ = try await run(["rename", udid, name])
    }

    public func erase(udid: String) async throws {
        if await isBooted(udid: udid) {
            try await shutdown(udid: udid)
        }
        _ = try await run(["erase", udid])
    }

    public func delete(udid: String) async throws {
        _ = try await run(["delete", udid])
    }

    public func boot(udid: String) async throws {
        do {
            _ = try await run(["boot", udid])
        } catch let error as SimulatorError where error.message.localizedCaseInsensitiveContains("Booted") {
            return
        }
    }

    public func shutdown(udid: String) async throws {
        do {
            _ = try await run(["shutdown", udid])
        } catch let error as SimulatorError where error.message.localizedCaseInsensitiveContains("Shutdown") {
            return
        }
    }

    private func isBooted(udid: String) async -> Bool {
        guard let output = try? await run(["list", "devices", "-j"]),
              let data = SchemeService.jsonPayload(from: output),
              let payload = try? JSONDecoder().decode(DevicePayload.self, from: data)
        else { return false }
        return payload.devices.values.flatMap { $0 }.contains {
            $0.udid == udid && $0.state.lowercased() == "booted"
        }
    }

    private func run(_ arguments: [String]) async throws -> String {
        let result = await ProcessService().capture(ProcessCommand("simctl", arguments))
        guard result.succeeded else {
            let error = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            if error.isEmpty == false {
                throw SimulatorError(error)
            }
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SimulatorError(output.isEmpty ? "The simulator command failed." : output)
        }
        return result.output
    }

    private struct Payload: Decodable {
        struct DeviceEntry: Decodable {
            let udid: String
            let name: String
            let state: String
            let deviceTypeIdentifier: String?
            let dataPath: String?
            let isAvailable: Bool?
        }

        struct DeviceTypeEntry: Decodable {
            let identifier: String
            let name: String
            let productFamily: String?
            let bundlePath: String?
        }

        struct RuntimeEntry: Decodable {
            struct SupportedDeviceType: Decodable {
                let identifier: String
            }

            let identifier: String
            let name: String
            let version: String
            let buildversion: String?
            let platform: String?
            let isAvailable: Bool?
            let supportedDeviceTypes: [SupportedDeviceType]?
        }

        let devices: [String: [DeviceEntry]]
        let devicetypes: [DeviceTypeEntry]
        let runtimes: [RuntimeEntry]
    }

    private struct DevicePayload: Decodable {
        struct DeviceEntry: Decodable {
            let udid: String
            let state: String
        }

        let devices: [String: [DeviceEntry]]
    }
}
