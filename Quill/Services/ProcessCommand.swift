import Foundation

public struct ProcessCommand: Sendable {
    public let tool: String
    public let arguments: [String]
    public let workingDirectory: URL?
    public let environment: [String: String]

    public init(
        _ tool: String,
        _ arguments: [String] = [],
        in workingDirectory: URL? = nil,
        environment: [String: String] = [:]
    ) {
        self.tool = tool
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
    }

    public var description: String {
        ([tool] + arguments).map(Self.quote).joined(separator: " ")
    }

    public var title: String {
        let name = URL(fileURLWithPath: tool).lastPathComponent
        guard let first = arguments.first else {
            return name
        }
        return "\(name) \(first)"
    }

    private static func quote(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,@+%"))
        if argument.isEmpty == false, argument.unicodeScalars.allSatisfy(safe.contains) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public struct ProcessResult: Sendable {
    public let status: Int32
    public let output: String
    public let errorOutput: String

    public init(status: Int32, output: String, errorOutput: String = "") {
        self.status = status
        self.output = output
        self.errorOutput = errorOutput
    }

    public var succeeded: Bool {
        status == 0
    }

    public var failureTail: [String] {
        let text = errorOutput.isEmpty ? output : errorOutput
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
}

public enum ProcessOutput: Sendable {
    case lines([String])
    case exit(status: Int32)
}
