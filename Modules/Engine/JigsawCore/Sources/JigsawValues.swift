import Foundation
import WorldModel

package enum JigsawID {
    package static func canonical(_ value: String, namespace: String = "minecraft") throws -> String {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { throw WorldError.invalid("Invalid resource ID: " + value) }
        let domain = parts.count == 2 ? String(parts[0]) : namespace
        let path = String(parts.last ?? "")
        let valid: (UInt8) -> Bool = { (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) }
        guard !domain.isEmpty, domain != ".", domain != "..", !path.isEmpty, domain.utf8.count <= 64, path.utf8.count <= 240,
            domain.utf8.allSatisfy(valid), path.utf8.allSatisfy({ $0 == 47 || valid($0) }),
            path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw WorldError.invalid("Invalid resource ID: " + value) }
        return domain + ":" + path
    }

    package static func resourcePath(_ id: String, directory: String, extension suffix: String) throws -> String {
        let canonical = try canonical(id)
        let parts = canonical.split(separator: ":", maxSplits: 1)
        return "data/\(parts[0])/\(directory)/\(parts[1]).\(suffix)"
    }
}

package enum JigsawJSON: Codable, Equatable, Sendable {
    case object([String: JigsawJSON])
    case array([JigsawJSON])
    case string(String)
    case number(Decimal)
    case bool(Bool)
    case null

    package init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let item = try? value.decode(Bool.self) {
            self = .bool(item)
        } else if let item = try? value.decode(String.self) {
            self = .string(item)
        } else if let item = try? value.decode([String: Self].self) {
            self = .object(item)
        } else if let item = try? value.decode([Self].self) {
            self = .array(item)
        } else {
            self = .number(try value.decode(Decimal.self))
        }
    }

    package func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .string(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .bool(let item): try value.encode(item)
        case .null: try value.encodeNil()
        }
    }

    package static func integer(_ value: Int) -> Self { .number(Decimal(value)) }
    package var fields: [String: Self]? { if case .object(let value) = self { value } else { nil } }
    package var items: [Self]? { if case .array(let value) = self { value } else { nil } }
    package var text: String? { if case .string(let value) = self { value } else { nil } }
    package var integer: Int? {
        guard case .number(let value) = self else { return nil }
        let integer = NSDecimalNumber(decimal: value).int64Value
        return value == Decimal(integer) ? Int(exactly: integer) : nil
    }
    package func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

package struct JigsawPoolElement: Codable, Equatable, Sendable, Identifiable {
    package var id: UUID
    package var template: String?
    package var weight: Int
    package var projection: String
    package var processors: String
    package var legacy: Bool
    package var extras: [String: JigsawJSON]
    package var entryExtras: [String: JigsawJSON]?
    package var processorInline: JigsawJSON?
    package var opaque: JigsawJSON?

    package init(template: String?, weight: Int = 1, projection: String = "rigid", processors: String = "minecraft:empty", legacy: Bool = false) {
        id = UUID()
        self.template = template
        self.weight = weight
        self.projection = projection
        self.processors = processors
        self.legacy = legacy
        extras = [:]
    }
}

package struct JigsawPool: Codable, Equatable, Sendable, Identifiable {
    package var id: String
    package var fallback: String
    package var elements: [JigsawPoolElement]
    package var extras: [String: JigsawJSON]
    package init(id: String, fallback: String = "minecraft:empty", elements: [JigsawPoolElement] = []) {
        self.id = id
        self.fallback = fallback
        self.elements = elements
        extras = [:]
    }
}

package struct JigsawGeneration: Codable, Equatable, Sendable {
    package var startPool = "minecraft:empty"
    package var startJigsawName = ""
    package var depth = 6
    package var maximumDistance = 80
    package var startHeight = 0
    package var heightmap = "WORLD_SURFACE_WG"
    package var terrainAdaptation = "beard_thin"
    package var biomeTag = "minecraft:is_overworld"
    package var spacing = 32
    package var separation = 8
    package var salt = 34_222_645
    package var structureExtras: [String: JigsawJSON] = [:]
    package var placementExtras: [String: JigsawJSON] = [:]
    package var structureSetExtras: [String: JigsawJSON]?
    package var startHeightExtras: [String: JigsawJSON]?
    package var naturalPlacement: Bool?
    package var maximumDistanceRange: ClosedRange<Int> { 1...(terrainAdaptation == "none" ? 128 : 116) }
    package init() {}
}

package struct JigsawFinding: Codable, Equatable, Sendable, Identifiable {
    package var id: String { severity + ":" + location + ":" + message }
    package let severity: String
    package let location: String
    package let message: String
    package let part: String?
    package let point: BlockPosition?
    package init(_ message: String, at location: String, warning: Bool = false, part: String? = nil, point: BlockPosition? = nil) {
        severity = warning ? "warning" : "error"
        self.location = location
        self.message = message
        self.part = part
        self.point = point
    }
}
