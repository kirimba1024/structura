import Foundation
import Minecraft
import WorldModel

package struct CrashReportHint: Identifiable, Equatable, Sendable {
    package enum Target: String, Sendable { case unknown, block, entity, player }
    package let id: Int
    package let target: Target
    package let position: BlockPosition
    package let dimension: String?
    package let identity: String?
    package let uuid: UUID?
    package let excerpt: String
    package init(id: Int, position: BlockPosition, dimension: String?, identity: String?, uuid: UUID?, excerpt: String, target: Target = .unknown) {
        self.id = id
        self.target = identity == "minecraft:player" ? .player : target
        self.position = position
        self.dimension = dimension
        self.identity = identity
        self.uuid = uuid
        self.excerpt = excerpt
    }
}

package enum CrashReportHints {
    package static let byteLimit = 1 << 20
    private static let identifier = try! NSRegularExpression(pattern: #"[a-z0-9_.-]+:[a-z0-9_./-]+"#)
    private static let uuid = try! NSRegularExpression(pattern: #"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"#)
    private static let locationFields: Set<String> = ["entity's exact location", "entity's block location", "block location", "block", "location"]
    private static let dimensionFields: Set<String> = ["dimension", "level dimension", "entity's dimension"]
    private static let identityFields: Set<String> = ["entity type", "block entity type", "block type", "name"]

    private struct Identity: Hashable {
        let point: BlockPosition
        let dimension: String?
        let kind: String?
        let target: CrashReportHint.Target
        let uuid: UUID?
    }

    private struct Dimension {
        private var present = false
        private(set) var value: String?

        mutating func include(_ candidate: String?) {
            if !present { value = candidate } else if value != candidate { value = nil }
            present = true
        }

        func resolving(_ fallback: String?) -> String? { present ? value : fallback }
    }

    package static func parse(_ text: String, check: () throws -> Void = {}) throws -> [CrashReportHint] {
        guard text.utf8.count <= byteLimit else { throw WorldError.invalid("Crash report text supports up to 1 MiB") }
        let lines = text.components(separatedBy: .newlines)
        let reportDimension = try commonDimension(in: lines, check: check)
        var result: [CrashReportHint] = []
        var seen = Set<Identity>()
        var start = 0
        var locations: [(line: Int, point: BlockPosition)] = []
        var dimension = Dimension()
        var kind: String?
        var target = CrashReportHint.Target.unknown
        var identity: UUID?
        func appendSection(endingAt end: Int) {
            let dimension = dimension.resolving(reportDimension)
            for location in locations where result.count < 256 {
                let key = Identity(
                    point: location.point, dimension: dimension, kind: kind, target: kind == "minecraft:player" ? .player : target, uuid: identity)
                guard seen.insert(key).inserted else { continue }
                let excerpt = lines[max(start, location.line - 4)..<min(end, location.line + 5)].joined(separator: "\n")
                result.append(
                    CrashReportHint(
                        id: result.count, position: location.point, dimension: dimension, identity: kind, uuid: identity, excerpt: excerpt, target: target))
            }
        }
        for i in lines.indices {
            if i & 255 == 0 { try check() }
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("-- ") {
                appendSection(endingAt: i)
                if result.count == 256 { return result }
                start = i
                locations = []
                dimension = Dimension()
                kind = nil
                let heading = line.lowercased()
                if heading.contains("block entity") {
                    target = .block
                } else if heading.contains("entity") {
                    target = .entity
                } else {
                    target = heading.contains("block") ? .block : .unknown
                }
                identity = nil
            }
            let fields = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let name = fields[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(fields[1])
            if locationFields.contains(name), let point = coordinate(value) {
                locations.append((i, point))
            } else if dimensionFields.contains(name) {
                dimension.include(dimensionValue(value))
            } else if kind == nil, identityFields.contains(name) {
                kind = first(identifier, in: value)
                if name == "entity type" { target = .entity }
                if name == "block type" || name == "block entity type" { target = .block }
            } else if identity == nil, ["entity uuid", "uuid"].contains(name) {
                identity = first(uuid, in: value).flatMap(UUID.init(uuidString:))
            }
        }
        appendSection(endingAt: lines.count)
        return result
    }

    private static func commonDimension(in lines: [String], check: () throws -> Void) throws -> String? {
        var dimension = Dimension()
        for i in lines.indices {
            if i & 255 == 0 { try check() }
            let fields = lines[i].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0].trimmingCharacters(in: .whitespaces).lowercased() == "level dimension" else { continue }
            dimension.include(dimensionValue(String(fields[1])))
        }
        return dimension.value
    }

    private static func dimensionValue(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespaces)
        return first(identifier, in: value) == value ? value : nil
    }

    private static func coordinate(_ text: String) -> BlockPosition? {
        let scanner = Scanner(string: text)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        _ = scanner.scanString("World:")
        _ = scanner.scanString("(")
        guard let x = scanner.scanDouble(), scanner.scanString(",") != nil,
            let y = scanner.scanDouble(), scanner.scanString(",") != nil, let z = scanner.scanDouble(),
            x.isFinite, y.isFinite, z.isFinite, abs(x) <= Double(WorldLimits.horizontal.upperBound), abs(z) <= Double(WorldLimits.horizontal.upperBound),
            y >= -2048, y < 2048
        else { return nil }
        return BlockPosition(x: Int(floor(x)), y: Int(floor(y)), z: Int(floor(z)))
    }

    private static func first(_ pattern: NSRegularExpression, in value: String) -> String? {
        pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)).flatMap { match in
            Range(match.range, in: value).map { String(value[$0]) }
        }
    }
}
