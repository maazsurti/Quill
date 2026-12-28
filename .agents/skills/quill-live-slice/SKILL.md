---
name: quill-live-slice
description: Build, debug, and optimize Quill's UIKit Live Slice hot-reload pipeline and embedded OpenDeviceHubEngine (IOSurface + IndigoHID) simulator preview.
---

# Quill Live Slice & Embedded Simulator

## Hot-reload (`SliceService.swift`)
- Use a unique `-module-name QuillSlice_<timestamp>` per slice so Objective-C runtime never returns a stale cached class object from an earlier `dlopen()`.
- Call `swift-frontend -emit-object` + `clang -dynamiclib` directly (skipping `xcrun` and `codesign` for simulator dylibs) with a persistent `-module-cache-path`.
- Bump `SliceService.hostVersion` whenever the embedded `QuillSliceHost` source changes so stale host binaries rebuild automatically.
- iOS 27 requires `UIScene` lifecycle (`UIApplicationSceneManifest`) in `QuillSliceHost/Info.plist`.
- For multi-file app targets (e.g. `FortyFiveLaundry`), compile with `-primary-file`, sibling sources from `<Target>.SwiftFileList`, `-I`/`-F` pointing at DerivedData products, `-plugin-path` for Swift macro plugins, and `-Xlinker -undefined -Xlinker dynamic_lookup`.

## Embedded simulator preview (`SimulatorStreamService.swift` + `SlicePreviewPane.swift`)
- Use `OpenDeviceHubEngine` (`IOSurface` + `IndigoHID`) instead of `ScreenCaptureKit` or `DeviceHub.app` (no TCC prompts, zero-copy Retina, real device bezel).
- Render `IOSurface` with a direct Metal `MTKView` quad shader (`MTLRenderPipelineState` sampling a cached `MTLTexture`), **not** `CALayer.contents = iosurface` (CoreAnimation caches reused `IOSurfaceRef` pointers) and **not** per-frame `CIContext`.
- Do not read `@Observable` frame counters inside SwiftUI `updateNSView`; push frames straight to the Metal view via `onFrame`.
- Mount `GeometryReader`/`ScrollView` only when `zoomScale > 1.01`.
- Target `adapter.openInput(udid, screenID: panel.screenID)` instead of default `0`, and override `acceptsFirstResponder` / `acceptsFirstMouse(for:)` on the Metal view.
- Handle trackpad pinch inside AppKit `override func magnify(with:)` instead of SwiftUI `.simultaneousGesture(MagnificationGesture())`, which competes with `mouseDown`/`mouseDragged`/`mouseUp` on `NSViewRepresentable`.
- Use `DragGesture(minimumDistance: 1, coordinateSpace: .global)` on edge resize handles so moving the handle does not invert `translation.width`.
