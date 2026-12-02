# Quill

A native macOS app that builds, installs and runs iOS apps by driving Xcode's command-line tools: `xcodebuild`, `simctl` and `devicectl`. It does not use the Xcode IDE.

## Always

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Regenerate the project with `xcodegen` after changing `project.yml`; commit the generated `.xcodeproj` with it.
- Keep the App Sandbox off. Quill spawns child processes.
- Never add code comments.

## Build

```sh
xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build
```

## Layout

- `Quill/App/` — app entry point.
- `Quill/Models/` — value types shared by services and views.
- `Quill/Services/` — process, project, scheme, destination, build, run and project-creation logic.
- `Quill/Views/` — SwiftUI views.
- `Quill/Resources/` — bundle resources, including the new-project template under `Templates/SwiftUIApp/`.

UI uses `@Observable` and SwiftUI. Services are not `MainActor` except controllers.
