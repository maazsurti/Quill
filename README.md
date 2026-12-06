# Quill

A native macOS app that builds, installs and runs iOS apps with Xcode's command-line tools.

![Quill with a SwiftUI project open](docs/images/hero.png)

## Features

- A syntax-highlighted editor with tabs, find and replace, completions, jump to definition and Option-click Quick Help.
- Schemes and destinations for simulators, devices and the Mac.
- Build, run and test without opening the Xcode IDE.
- Build errors appear inline on the line they belong to and in the Issues navigator.
- A console for the running app's output and a built-in terminal.
- Working-tree changes and commit history with diffs.
- Swift package dependencies, signing settings and new project creation.

## Screenshots

An expanded 2 Issues card on the line that failed to compile:

![Two build errors in an expanded 2 Issues card under the failing line](docs/images/issues.png)

Quick Help for a documented function:

![The Quick Help popover for a Swift function with parameters](docs/images/quick-help.png)

The console while the app runs on a simulator:

![The console showing app output during a run](docs/images/console.png)

## Requirements

- macOS 26 or later.
- Xcode 26 or later.

## Install

Download Quill 0.1 from [GitHub Releases](https://github.com/maazsurti/Quill/releases/latest), open the DMG and drag Quill to Applications.

## Build from source

```sh
xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build
```

## Acknowledgements

Quill's editor is built on [CodeEdit](https://github.com/CodeEditApp/CodeEdit)'s source editor and text view, both MIT licensed. Other third-party code and its licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

Quill is released under the MIT License. See [LICENSE](LICENSE).

Third-party code and its licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
