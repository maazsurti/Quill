import Foundation

enum CompileCommands {
    enum CLLanguage: String, Sendable {
        case objectiveC = "objective-c"
        case objectiveCpp = "objective-c++"
        case c
        case cpp
    }

    static func targetTriple(settings: [String: String]) -> String? {
        guard settings["SDKROOT"] != nil else { return nil }
        let archs = (settings["ARCHS"] ?? "arm64").split(separator: " ").map(String.init)
        let arch = archs.first { $0.hasPrefix("arm") } ?? archs.first ?? "arm64"
        let platform = settings["PLATFORM_NAME"] ?? ""
        let key = settings["DEPLOYMENT_TARGET_SETTING_NAME"] ?? ""
        let version = settings[key] ?? settings["MACOSX_DEPLOYMENT_TARGET"] ?? ""
        switch platform {
        case "iphonesimulator": return "\(arch)-apple-ios\(version)-simulator"
        case "iphoneos": return "\(arch)-apple-ios\(version)"
        case "macosx": return "\(arch)-apple-macos\(version)"
        case "appletvsimulator": return "\(arch)-apple-tvos\(version)-simulator"
        case "appletvos": return "\(arch)-apple-tvos\(version)"
        case "watchsimulator": return "\(arch)-apple-watchos\(version)-simulator"
        case "watchos": return "\(arch)-apple-watchos\(version)"
        case "xrsimulator": return "\(arch)-apple-xros\(version)-simulator"
        case "xros": return "\(arch)-apple-xros\(version)"
        default: return nil
        }
    }

    static func swiftArguments(
        settings: [String: String],
        files: [URL],
        searchPaths extraSearchPaths: [String] = [],
        clangIncludes: [String] = [],
        moduleMaps: [URL] = []
    ) -> [String]? {
        guard let sdk = settings["SDKROOT"], let triple = targetTriple(settings: settings) else { return nil }
        var args = ["/usr/bin/swiftc"]
        args += ["-module-name", settings["PRODUCT_MODULE_NAME"] ?? settings["PRODUCT_NAME"] ?? "Module"]
        args += ["-sdk", sdk, "-target", triple, "-Onone"]
        let major = (settings["SWIFT_VERSION"] ?? "6.0").split(separator: ".").first.map(String.init) ?? "6"
        args += ["-swift-version", major]
        var products: [String] = []
        if let raw = settings["BUILT_PRODUCTS_DIR"] {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { products.append(trimmed) }
        }
        var searchPaths = extraSearchPaths
        if searchPaths.isEmpty {
            searchPaths = products + paths(settings["SWIFT_INCLUDE_PATHS"])
        }
        for path in deduplicated(searchPaths) {
            args += ["-I", path]
        }
        for path in deduplicated(searchPaths + products + paths(settings["FRAMEWORK_SEARCH_PATHS"])) {
            args += ["-F", path]
        }
        for map in moduleMaps {
            args += ["-Xcc", "-fmodule-map-file=\(map.path)"]
        }
        for path in deduplicated(clangIncludes + paths(settings["HEADER_SEARCH_PATHS"])) {
            args += ["-Xcc", "-I\(path)"]
        }
        for definition in list(settings["GCC_PREPROCESSOR_DEFINITIONS"]) {
            args += ["-Xcc", "-D\(definition)"]
        }
        for condition in list(settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"]) {
            args += ["-D\(condition)"]
        }
        if settings["ENABLE_TESTABILITY"] == "YES" {
            args.append("-enable-testing")
        }
        if settings["CLANG_ENABLE_MODULES"] == "YES" {
            args += ["-Xcc", "-fmodules"]
        }
        if let bridging = settings["SWIFT_OBJC_BRIDGING_HEADER"], !bridging.isEmpty {
            args += ["-import-objc-header", bridging]
        }
        if let indexStore = settings["INDEX_STORE_PATH"], !indexStore.isEmpty {
            args += ["-index-store-path", indexStore]
        }
        args += files.map(\.path)
        return args
    }

    static func clangArguments(
        settings: [String: String],
        file: URL,
        language: CLLanguage,
        clangIncludes: [String] = [],
        moduleMaps: [URL] = []
    ) -> [String]? {
        guard let sdk = settings["SDKROOT"], let triple = targetTriple(settings: settings) else { return nil }
        var args = ["/usr/bin/clang", "-x", language.rawValue, "-target", triple, "-isysroot", sdk]
        for map in moduleMaps {
            args += ["-fmodule-map-file=\(map.path)"]
        }
        for path in clangIncludes + list(settings["HEADER_SEARCH_PATHS"]) + list(settings["BUILT_PRODUCTS_DIR"]) {
            args += ["-I", path]
        }
        for path in list(settings["BUILT_PRODUCTS_DIR"]) + list(settings["FRAMEWORK_SEARCH_PATHS"]) {
            args += ["-F", path]
        }
        for definition in list(settings["GCC_PREPROCESSOR_DEFINITIONS"]) {
            args += ["-D\(definition)"]
        }
        if settings["CLANG_ENABLE_MODULES"] == "YES" {
            args.append("-fmodules")
        }
        if settings["CLANG_ENABLE_OBJC_ARC"] == "YES" {
            args.append("-fobjc-arc")
        }
        if let indexStore = settings["INDEX_STORE_PATH"], !indexStore.isEmpty {
            args += ["-index-store-path", indexStore]
        }
        args += ["-c", file.path]
        return args
    }

    static func paths(_ value: String?) -> [String] {
        guard let value else { return [] }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let items: [String]
        if trimmed.contains("\n") {
            items = trimmed.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            var merged: [String] = []
            for item in list(trimmed) {
                if merged.isEmpty || item.hasPrefix("/") {
                    merged.append(item)
                } else {
                    merged[merged.count - 1] += " " + item
                }
            }
            items = merged
        }
        return items.filter { !$0.isEmpty && !$0.contains("*") }
    }

    static func list(_ value: String?) -> [String] {
        guard let value else { return [] }
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        for character in value {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                continue
            }
            if let quoteChar = quote {
                if character == quoteChar {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                continue
            }
            if character.isWhitespace {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func deduplicated(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    static func clangLanguage(for url: URL) -> CLLanguage {
        switch url.pathExtension.lowercased() {
        case "mm": .objectiveCpp
        case "m", "h", "metal": .objectiveC
        case "c": .c
        default: .cpp
        }
    }
}
