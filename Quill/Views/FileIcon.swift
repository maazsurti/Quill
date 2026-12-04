import AppKit
import SwiftUI

struct FileIconSpec: Equatable {
    let symbol: String
    let tone: FileIcon.Tone
    let usesXcodePackageImage: Bool

    init(symbol: String, tone: FileIcon.Tone, usesXcodePackageImage: Bool = false) {
        self.symbol = symbol
        self.tone = tone
        self.usesXcodePackageImage = usesXcodePackageImage
    }
}

enum FileIcon {
    enum Tone: String, Equatable {
        case orange
        case blue
        case teal
        case amber
        case scarlet
        case cyan
        case steel
        case purple
        case green
        case red
        case indigo
        case pink
        case folderBlue

        var color: Color {
            switch self {
            case .orange: .orange
            case .blue: .blue
            case .teal: .teal
            case .amber: FileIcon.amber
            case .scarlet: FileIcon.scarlet
            case .cyan: .cyan
            case .steel: FileIcon.steel
            case .purple: .purple
            case .green: .green
            case .red: .red
            case .indigo: .indigo
            case .pink: .pink
            case .folderBlue: FileIcon.folderBlue
            }
        }
    }

    enum FileType: String {
        case adb
        case aif
        case avi
        case bash
        case c
        case cetheme
        case clj
        case cls
        case cs
        case css
        case csv
        case d
        case dart
        case elm
        case entitlements
        case env
        case ex
        case example
        case f95
        case fs
        case gitignore
        case go
        case gs
        case h
        case hs
        case html
        case ico
        case java
        case jl
        case jpeg
        case jpg
        case js
        case json
        case jsx
        case kt
        case l
        case LICENSE
        case lock
        case lsp
        case lua
        case m
        case Makefile
        case md
        case metal
        case mid
        case mjs
        case mk
        case mod
        case mov
        case mp3
        case mp4
        case pas
        case pdf
        case pl
        case plist
        case png
        case py
        case resolved
        case rb
        case rs
        case rtf
        case scm
        case scpt
        case sh
        case ss
        case storyboard
        case strings
        case sum
        case svg
        case swift
        case swiftinterface
        case swiftmodule
        case toml
        case ts
        case tsx
        case txt = "text"
        case vue
        case wav
        case xcassets
        case xcconfig
        case xcprivacy
        case xcstrings
        case xib
        case xcodeproj
        case xcworkspace
        case xml
        case yml
        case zsh
    }

    static func spec(for url: URL, isDirectory: Bool, isPackage: Bool = false) -> FileIconSpec {
        if isDirectory {
            return FileIconSpec(
                symbol: isPackage ? "shippingbox" : folderSymbol(for: url),
                tone: .folderBlue,
                usesXcodePackageImage: isPackage
            )
        }
        let type = fileType(for: url)
        return FileIconSpec(symbol: symbol(for: type), tone: tone(for: type))
    }

    static func folderSymbol(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "xcassets": "photo.on.rectangle.angled"
        case "xcodeproj", "xcworkspace": "shippingbox"
        case "playground": "swift"
        default: "folder.fill"
        }
    }

    static func fileType(for url: URL) -> FileType? {
        let name = url.lastPathComponent
        if let exact = FileType(rawValue: name) {
            return exact
        }
        if let special = specialType(for: name) {
            return special
        }
        let extensions = name.dropFirst().components(separatedBy: ".").reversed()
        return extensions.compactMap { FileType(rawValue: $0.lowercased()) }.first
    }

    private static func specialType(for name: String) -> FileType? {
        switch name {
        case ".gitignore": .gitignore
        case ".gitattributes": .gitignore
        case "LICENSE", "LICENSE.md", "LICENCE": .LICENSE
        case "Makefile", "makefile": .Makefile
        case ".env": .env
        case ".swiftformat", ".swiftlint.yml": .yml
        default: nil
        }
    }

    static func symbol(for type: FileType?) -> String {
        switch type {
        case .json, .yml, .resolved, .toml:
            return "curlybraces"
        case .lock:
            return "lock.doc"
        case .css:
            return "curlybraces"
        case .js, .mjs:
            return "chevron.left.forwardslash.chevron.right"
        case .jsx, .tsx:
            return "atom"
        case .swift, .swiftinterface, .swiftmodule:
            return "swift"
        case .env, .example:
            return "gearshape.fill"
        case .gitignore:
            return "arrow.triangle.branch"
        case .pdf, .png, .jpg, .jpeg, .ico:
            return "photo"
        case .svg:
            return "square.fill.on.circle.fill"
        case .entitlements, .xcprivacy:
            return "checkmark.seal"
        case .plist:
            return "tablecells"
        case .md, .txt:
            return "doc.plaintext"
        case .rtf:
            return "doc.richtext"
        case .html, .xml:
            return "chevron.left.forwardslash.chevron.right"
        case .LICENSE:
            return "key.fill"
        case .java:
            return "cup.and.saucer"
        case .py:
            return "chevron.left.forwardslash.chevron.right"
        case .rb:
            return "diamond"
        case .strings, .xcstrings:
            return "text.quote"
        case .h:
            return "h.square"
        case .m:
            return "m.square"
        case .vue:
            return "v.square"
        case .go:
            return "g.square"
        case .sum:
            return "s.square"
        case .mod:
            return "m.square"
        case .bash, .sh, .Makefile, .zsh:
            return "terminal"
        case .rs:
            return "r.square"
        case .wav, .mp3, .aif, .mid:
            return "speaker.wave.2"
        case .avi, .mp4, .mov:
            return "film"
        case .scpt:
            return "applescript"
        case .xcconfig:
            return "gearshape.2"
        case .cetheme:
            return "paintbrush"
        case .storyboard, .xib:
            return "rectangle.on.rectangle"
        case .metal:
            return "cube.transparent"
        case .csv:
            return "tablecells"
        case .xcassets:
            return "photo.on.rectangle.angled"
        case .xcworkspace:
            return "shippingbox"
        case .xcodeproj:
            return "shippingbox"
        case .dart:
            return "chevron.left.forwardslash.chevron.right"
        case .adb, .clj, .cls, .cs, .d, .elm, .ex, .f95, .fs, .gs, .hs,
             .jl, .kt, .l, .lsp, .lua, .mk, .pas, .pl, .scm, .ss:
            return "doc.plaintext"
        default:
            return "doc"
        }
    }

    static func tone(for type: FileType?) -> Tone {
        switch type {
        case .swift, .swiftinterface, .swiftmodule, .html, .rs:
            return .orange
        case .java, .jpg, .png, .svg, .ts, .xml, .xcodeproj, .xcworkspace, .xcassets:
            return .blue
        case .css:
            return .teal
        case .js, .mjs, .py, .entitlements, .LICENSE:
            return .amber
        case .json, .resolved, .rb, .strings, .xcstrings, .yml:
            return .scarlet
        case .jsx, .tsx:
            return .cyan
        case .plist, .xcconfig, .sh, .md, .txt:
            return .steel
        case .c, .cetheme:
            return .purple
        case .vue:
            return .green
        case .h:
            return .red
        case .m:
            return .indigo
        case .go:
            return .cyan
        case .sum, .mod:
            return .pink
        case .Makefile:
            return .red
        case .metal:
            return .indigo
        case .csv:
            return .green
        case .storyboard, .xib:
            return .purple
        case .pdf:
            return .red
        case .bash, .zsh:
            return .steel
        default:
            return .steel
        }
    }

    static let folderBlue = Color(nsColor: NSColor(name: "FileIconFolderBlue") { appearance in
        Self.isDark(appearance)
            ? NSColor(displayP3Red: 0.365, green: 0.698, blue: 0.859, alpha: 1)
            : NSColor(displayP3Red: 0.125, green: 0.698, blue: 0.973, alpha: 1)
    })

    static let amber = Color(nsColor: NSColor(name: "FileIconAmber") { appearance in
        Self.isDark(appearance)
            ? NSColor(displayP3Red: 0.961, green: 0.812, blue: 0.302, alpha: 1)
            : NSColor(displayP3Red: 0.784, green: 0.635, blue: 0.133, alpha: 1)
    })

    static let scarlet = Color(nsColor: NSColor(name: "FileIconScarlet") { appearance in
        Self.isDark(appearance)
            ? NSColor(displayP3Red: 0.960, green: 0.475, blue: 0.376, alpha: 1)
            : NSColor(displayP3Red: 0.956, green: 0.303, blue: 0.176, alpha: 1)
    })

    static let steel = Color(nsColor: NSColor(name: "FileIconSteel") { appearance in
        Self.isDark(appearance)
            ? NSColor(displayP3Red: 0.585, green: 0.690, blue: 0.749, alpha: 1)
            : NSColor(displayP3Red: 0.373, green: 0.463, blue: 0.522, alpha: 1)
    })

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

struct FileIconView: View {
    let spec: FileIconSpec
    var size: CGFloat = 13
    var weight: Font.Weight = .regular

    var body: some View {
        Image(systemName: spec.symbol)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(spec.tone.color)
            .frame(width: size + 3, height: size + 3)
            .accessibilityHidden(true)
    }
}
