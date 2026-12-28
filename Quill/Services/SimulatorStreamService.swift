import AppKit
import CoreGraphics
import Foundation
import IOSurface
import Observation
import OpenDeviceHubEngine
import QuartzCore

@MainActor
@Observable
final class SimulatorStreamService {
    enum State: Equatable {
        case idle
        case starting
        case streaming
        case noBootedSimulator
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var devices: [DeviceInfo] = []
    private(set) var selectedUDID: String?
    private(set) var deviceName: String?
    private(set) var deviceMetrics: DeviceMetrics?
    private(set) var inputStatus: String?
    private(set) var latestSurface: IOSurface?
    private(set) var frameSize: CGSize = .zero
    private(set) var frameTick: UInt64 = 0
    var onFrame: ((IOSurface, CGSize) -> Void)?

    private var adapter: (any SimulatorAdapter)?
    private var displaySession: (any DisplaySession)?
    private var inputSession: (any InputSession)?
    private var frameTask: Task<Void, Never>?
    private let simulatorService = SimulatorService()
    private var isLoadingDevices = false

    func refreshDevices() {
        guard !isLoadingDevices else { return }
        isLoadingDevices = true
        let existingAdapter = self.adapter
        Task { @MainActor [weak self] in
            defer { self?.isLoadingDevices = false }
            do {
                let (resolvedAdapter, sorted) = try await Task.detached(priority: .userInitiated) {
                    let active = try existingAdapter ?? AdapterFactory.make(for: XcodeLocator.locate())
                    let all = try active.devices().sorted { lhs, rhs in
                        if lhs.state == .booted, rhs.state != .booted { return true }
                        if lhs.state != .booted, rhs.state == .booted { return false }
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }
                    return (active, all)
                }.value
                self?.adapter = resolvedAdapter
                self?.devices = sorted
            } catch {
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    func start(preferredUDID: String? = nil) async {
        guard state != .starting else { return }
        if state == .streaming, preferredUDID == nil || preferredUDID == selectedUDID {
            return
        }
        stop(keepState: true)
        state = .starting

        do {
            let existingAdapter = self.adapter
            let (activeAdapter, sortedDevices) = try await Task.detached(priority: .userInitiated) {
                let active = try existingAdapter ?? AdapterFactory.make(for: XcodeLocator.locate())
                let all = try active.devices().sorted { lhs, rhs in
                    if lhs.state == .booted, rhs.state != .booted { return true }
                    if lhs.state != .booted, rhs.state == .booted { return false }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return (active, all)
            }.value
            self.adapter = activeAdapter
            self.devices = sortedDevices

            let targetDevice: DeviceInfo?
            if let preferredUDID {
                targetDevice = devices.first(where: { $0.udid == preferredUDID })
            } else if let selectedUDID,
                      let existing = devices.first(where: { $0.udid == selectedUDID && $0.state == .booted }) {
                targetDevice = existing
            } else {
                targetDevice = devices.first(where: { $0.state == .booted })
            }

            guard var device = targetDevice else {
                state = .noBootedSimulator
                return
            }

            if device.state != .booted {
                try await simulatorService.boot(udid: device.udid)
                for _ in 0..<40 {
                    try await Task.sleep(for: .milliseconds(300))
                    let polled = (try? await Task.detached(priority: .userInitiated) {
                        try activeAdapter.devices()
                    }.value) ?? []
                    if let updated = polled.first(where: { $0.udid == device.udid }), updated.state == .booted {
                        device = updated
                        break
                    }
                }
            }

            let display = try activeAdapter.openDisplay(device.udid)
            display.setBezelEnabled(true)
            let panels = (try? activeAdapter.panels(device.udid)) ?? []
            var openedInput: (any InputSession)?
            var inputErr: String?
            do {
                if let firstPanel = panels.first {
                    openedInput = try activeAdapter.openInput(device.udid, screenID: firstPanel.screenID)
                } else {
                    openedInput = try activeAdapter.openInput(device.udid)
                }
            } catch {
                inputErr = error.localizedDescription
            }

            self.displaySession = display
            self.inputSession = openedInput
            self.inputStatus = openedInput == nil ? (inputErr ?? "No input session") : nil
            self.selectedUDID = device.udid
            self.deviceName = device.name
            self.deviceMetrics = DeviceMetricsCache.shared.metrics(forIdentifier: device.deviceTypeIdentifier)
            self.frameSize = display.pixelSize
            self.state = .streaming

            frameTask?.cancel()
            frameTask = Task { @MainActor [weak self] in
                for await frame in display.frames {
                    guard !Task.isCancelled, let self else { break }
                    let surface = frame.surface as IOSurface
                    self.latestSurface = surface
                    self.onFrame?(surface, self.frameSize)
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop(keepState: Bool = false) {
        frameTask?.cancel()
        frameTask = nil
        displaySession?.close()
        inputSession?.close()
        displaySession = nil
        inputSession = nil
        if !keepState {
            state = .idle
        }
    }

    func shutdown(udid: String) async {
        if selectedUDID == udid {
            stop()
        }
        try? await simulatorService.shutdown(udid: udid)
        refreshDevices()
    }

    func delete(udid: String) async {
        if selectedUDID == udid {
            stop()
            selectedUDID = nil
            deviceName = nil
            deviceMetrics = nil
        }
        try? await simulatorService.delete(udid: udid)
        refreshDevices()
        if devices.contains(where: { $0.state == .booted }) {
            await start()
        } else {
            state = .noBootedSimulator
        }
    }

    private func ensureAdapter() throws -> any SimulatorAdapter {
        if let adapter {
            return adapter
        }
        let install = try XcodeLocator.locate()
        let created = try AdapterFactory.make(for: install)
        adapter = created
        return created
    }

    func sendTouch(phase: TouchEvent.Phase, normalizedPoint: CGPoint) {
        guard let inputSession else { return }
        let clamped = CGPoint(
            x: max(0, min(1, normalizedPoint.x)),
            y: max(0, min(1, normalizedPoint.y))
        )
        let edge: TouchEvent.Edge
        if phase == .began {
            if clamped.y > 0.94 {
                edge = .bottom
            } else if clamped.y < 0.04 {
                edge = .top
            } else {
                edge = .none
            }
        } else {
            edge = .none
        }
        let event = TouchEvent(phase: phase, points: [clamped], edge: edge)
        Task { @MainActor [weak self] in
            do {
                try await inputSession.touch(event)
            } catch {
                self?.inputStatus = error.localizedDescription
            }
        }
    }

    func pressHome() {
        Task { await goHome() }
    }

    func openAppSwitcher() {
        Task { await showAppSwitcher() }
    }

    func goHome() async {
        guard let inputSession else { return }
        do {
            try await SystemGesture.home(on: inputSession)
        } catch {
            do {
                try await inputSession.button(.home, phase: .down)
                try await Task.sleep(for: .milliseconds(60))
                try await inputSession.button(.home, phase: .up)
            } catch {
                inputStatus = error.localizedDescription
            }
        }
    }

    func showAppSwitcher() async {
        guard let inputSession else { return }
        do {
            try await SystemGesture.appSwitcher(on: inputSession)
        } catch {
            inputStatus = error.localizedDescription
        }
    }

    func setHardwareButton(_ button: HardwareButton, pressed: Bool) {
        guard let inputSession else { return }
        Task { @MainActor [weak self] in
            do {
                try await inputSession.button(button, phase: pressed ? .down : .up)
            } catch {
                self?.inputStatus = error.localizedDescription
            }
        }
    }

    func pressHardwareButton(_ button: HardwareButton, holdMilliseconds: Int = 80) async {
        guard let inputSession else { return }
        do {
            try await inputSession.button(button, phase: .down)
            try await Task.sleep(for: .milliseconds(max(20, holdMilliseconds)))
            try await inputSession.button(button, phase: .up)
        } catch {
            inputStatus = error.localizedDescription
        }
    }
}
