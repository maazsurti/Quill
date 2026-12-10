import Darwin
import Foundation

func run(_ arguments: [String]) throws {
    var bundleID = "app.quill.Quill"
    var tokens: [String] = []
    var index = 0
    while index < arguments.count {
        let token = arguments[index]
        if token == "--bundle-id" {
            guard index + 1 < arguments.count else {
                throw CLIError("--bundle-id needs a value.")
            }
            bundleID = arguments[index + 1]
            index += 2
        } else if token.hasPrefix("--bundle-id=") {
            bundleID = String(token.dropFirst("--bundle-id=".count))
            index += 1
        } else {
            tokens.append(token)
            index += 1
        }
    }

    guard let name = tokens.first else {
        printGlobalHelp()
        return
    }
    if name == "--help" || name == "-h" || name == "help" {
        printGlobalHelp()
        return
    }
    guard let command = Registry.commands.first(where: { $0.name == name }) else {
        throw CLIError("Unknown command \(name). Run quillctl --help.")
    }
    let remaining = Array(tokens.dropFirst())
    if remaining.contains("--help") || remaining.contains("-h") {
        printCommandHelp(command)
        return
    }

    let values = try parse(command, tokens: remaining)
    switch try command.route(values) {
    case let .remote(remoteName, remoteArguments):
        let result = try QuillClient(bundleID: bundleID).send(
            command: remoteName,
            arguments: remoteArguments
        )
        try printJSON(result)
    case let .local(result):
        try printJSON(result)
    }
}

func parse(_ command: CommandSpec, tokens: [String]) throws -> [String: Any] {
    var values: [String: Any] = [:]
    var positionals: [String] = []
    var index = 0
    while index < tokens.count {
        let token = tokens[index]
        guard token.hasPrefix("--") else {
            positionals.append(token)
            index += 1
            continue
        }
        let body = String(token.dropFirst(2))
        let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts[0])
        guard let argument = command.arguments.first(where: { $0.name == name }) else {
            throw CLIError("Unknown option --\(name) for \(command.name).")
        }
        let raw: String
        if parts.count > 1 {
            raw = String(parts[1])
        } else if argument.type == .boolean {
            raw = "true"
        } else {
            guard index + 1 < tokens.count else {
                throw CLIError("--\(name) needs a value.")
            }
            raw = tokens[index + 1]
            index += 1
        }
        values[argument.name] = try convert(raw, as: argument, command: command)
        index += 1
    }

    let positionalArguments = command.arguments.filter(\.positional)
    guard positionals.count <= positionalArguments.count else {
        throw CLIError("Too many arguments for \(command.name).")
    }
    for (offset, raw) in positionals.enumerated() {
        let argument = positionalArguments[offset]
        values[argument.name] = try convert(raw, as: argument, command: command)
    }

    for argument in command.arguments where argument.required && values[argument.name] == nil {
        throw CLIError("Missing \(argument.positional ? "argument" : "option") \(argument.positional ? "<\(argument.name)>" : "--\(argument.name)").")
    }
    return values
}

func convert(_ raw: String, as argument: ArgumentSpec, command: CommandSpec) throws -> Any {
    switch argument.type {
    case .string:
        return raw
    case .integer:
        guard let value = Int(raw) else {
            throw CLIError("--\(argument.name) needs an integer, not \(raw).")
        }
        return value
    case .boolean:
        return raw == "true" || raw == "1"
    case .path:
        if raw == "__empty__" {
            return raw
        }
        let expanded = NSString(string: raw).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(expanded)
            .standardizedFileURL.path
    }
}

func printGlobalHelp() {
    print("Usage: quillctl [--bundle-id <id>] <command> [arguments]")
    print("")
    print("Drives a running Quill instance over its local automation socket.")
    print("")
    print("Commands:")
    for command in Registry.commands {
        print("  \(commandUsage(command, includeBundleID: false))")
        print("      \(command.description)")
    }
    print("")
    print("Options:")
    print("  --bundle-id <id>  Instance to drive. Defaults to app.quill.Quill.")
    print("  --help            Show help for a command.")
    print("")
    print("Run 'quillctl <command> --help' for a command's arguments.")
}

func commandUsage(_ command: CommandSpec, includeBundleID: Bool) -> String {
    let positional = command.arguments.filter(\.positional).map { argument in
        argument.required ? "<\(argument.name)>" : "[<\(argument.name)>]"
    }
    let options = command.arguments.filter { !$0.positional }.map { argument -> String in
        let value = argument.type == .boolean ? "" : " <\(argument.type.rawValue)>"
        let option = "--\(argument.name)\(value)"
        return argument.required ? option : "[\(option)]"
    }
    let prefix = includeBundleID ? ["quillctl", "[--bundle-id <id>]", command.name] : ["quillctl", command.name]
    return (prefix + positional + options).joined(separator: " ")
}

func printCommandHelp(_ command: CommandSpec) {
    print("Usage: \(commandUsage(command, includeBundleID: true))")
    print("")
    print(command.description)
    print("")
    if !command.arguments.isEmpty {
        print("Arguments:")
        for argument in command.arguments {
            let label = argument.positional
                ? (argument.required ? "<\(argument.name)>" : "[<\(argument.name)>]")
                : "--\(argument.name) <\(argument.type.rawValue)>"
            print("  \(label.padding(toLength: 26, withPad: " ", startingAt: 0))\(argument.description)")
        }
    }
}

func printJSON(_ value: Any) throws {
    let data = try JSONSerialization.data(
        withJSONObject: value,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

do {
    try run(Array(CommandLine.arguments.dropFirst()))
} catch {
    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    FileHandle.standardError.write(Data("quillctl: \(message)\n".utf8))
    exit(1)
}
