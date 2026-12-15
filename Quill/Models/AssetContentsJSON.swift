import Foundation

enum AssetJSONError: LocalizedError, Equatable {
    case unreadable(String)
    case malformed(String)
    case notObject(String)

    var errorDescription: String? {
        switch self {
        case let .unreadable(path):
            return "Couldn't read \(path)."
        case let .malformed(path):
            return "\(path) isn't valid JSON."
        case let .notObject(path):
            return "\(path) isn't a JSON object."
        }
    }
}

enum AssetJSONValue: Sendable, Equatable {
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null
    case array([AssetJSONValue])
    case object([String: AssetJSONValue])

    var objectValue: [String: AssetJSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    var arrayValue: [AssetJSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    static func parse(_ data: Data) throws -> AssetJSONValue {
        return convert(try JSONSerialization.jsonObject(with: data))
    }

    private static func convert(_ value: Any) -> AssetJSONValue {
        if value is NSNull { return .null }
        if let string = value as? String { return .string(string) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let type = String(cString: number.objCType)
            if type == "f" || type == "d" {
                return .double(number.doubleValue)
            }
            return .int(number.int64Value)
        }
        if let array = value as? [Any] {
            return .array(array.map(convert))
        }
        if let object = value as? [String: Any] {
            return .object(object.mapValues(convert))
        }
        return .null
    }

    func serialized() -> String {
        var text = ""
        write(self, indent: 0, into: &text)
        return text
    }

    private func write(_ value: AssetJSONValue, indent: Int, into text: inout String) {
        let pad = String(repeating: "  ", count: indent)
        let innerPad = String(repeating: "  ", count: indent + 1)
        switch value {
        case let .string(string):
            text += Self.quoted(string)
        case let .int(number):
            text += String(number)
        case let .double(number):
            if number == number.rounded(), abs(number) < 9.0e15 {
                text += String(Int64(number))
            } else {
                text += String(number)
            }
        case let .bool(bool):
            text += bool ? "true" : "false"
        case .null:
            text += "null"
        case let .array(values):
            if values.isEmpty {
                text += "[]"
            } else {
                text += "[\n"
                for (offset, element) in values.enumerated() {
                    text += innerPad
                    write(element, indent: indent + 1, into: &text)
                    if offset < values.count - 1 { text += "," }
                    text += "\n"
                }
                text += pad + "]"
            }
        case let .object(object):
            if object.isEmpty {
                text += "{}"
            } else {
                text += "{\n"
                let keys = object.keys.sorted()
                for (offset, key) in keys.enumerated() {
                    text += innerPad + Self.quoted(key) + " : "
                    write(object[key] ?? .null, indent: indent + 1, into: &text)
                    if offset < keys.count - 1 { text += "," }
                    text += "\n"
                }
                text += pad + "}"
            }
        }
    }

    private static func quoted(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"":
                result += "\\\""
            case "\\":
                result += "\\\\"
            case "\n":
                result += "\\n"
            case "\r":
                result += "\\r"
            case "\t":
                result += "\\t"
            default:
                if scalar.value < 0x20 {
                    result += String(format: "\\u%04x", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        result += "\""
        return result
    }

    static func loadObject(at directory: URL) throws -> [String: AssetJSONValue]? {
        let url = directory.appendingPathComponent("Contents.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AssetJSONError.unreadable(url.path)
        }
        let value: AssetJSONValue
        do {
            value = try parse(data)
        } catch {
            throw AssetJSONError.malformed(url.path)
        }
        guard let object = value.objectValue else {
            throw AssetJSONError.notObject(url.path)
        }
        return object
    }

    static func loadObject(data: Data) throws -> [String: AssetJSONValue]? {
        let value = try parse(data)
        return value.objectValue
    }

    static func writeObject(_ object: [String: AssetJSONValue], to directory: URL) throws {
        let value = AssetJSONValue.object(object)
        var text = value.serialized()
        if !text.hasSuffix("\n") { text += "\n" }
        try Data(text.utf8).write(to: directory.appendingPathComponent("Contents.json"), options: .atomic)
    }

    static var defaultInfo: [String: AssetJSONValue] {
        ["author": .string("xcode"), "version": .int(1)]
    }

    static func defaultContents(kind: String) -> [String: AssetJSONValue] {
        switch kind {
        case "colorset":
            return [
                "colors": .array([.object(["idiom": .string("universal")])]),
                "info": .object(defaultInfo),
            ]
        case "imageset":
            return [
                "images": .array(["1x", "2x", "3x"].map { scale in
                    AssetJSONValue.object(["idiom": .string("universal"), "scale": .string(scale)])
                }),
                "info": .object(defaultInfo),
            ]
        default:
            return ["info": .object(defaultInfo)]
        }
    }
}
