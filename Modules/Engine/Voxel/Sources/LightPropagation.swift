import Formats
import Foundation
import WorldModel

package enum LightPropagation {
    package struct Patch: Codable, Equatable, Sendable {
        package var sections: [Int: SavedLightSection] = [:]
        package var issues: [String] = []
        package init(sections: [Int: SavedLightSection] = [:], issues: [String] = []) {
            self.sections = sections
            self.issues = issues
        }
    }

    package static func calculate(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn],
        changed: [ColumnAddress: [Int: Data]], height: WorldHeight?, check: () throws -> Void = {}
    ) throws -> [ColumnAddress: Patch] {
        let update = try prepare(before: before, after: after, changed: changed, check: check)
        return try calculate(update, after: after, height: height, check: check)
    }

    package struct Update: Sendable {
        package fileprivate(set) var columns = Set<ColumnAddress>()
        fileprivate var points = Set<BlockPosition>()
        fileprivate var skyRemoval = Set<BlockPosition>()
        fileprivate var blockRemoval = Set<BlockPosition>()
        fileprivate var issues = Set<ColumnAddress>()
        fileprivate var properties = PropertyCache()

        package var isEmpty: Bool { points.isEmpty && issues.isEmpty }
    }

    package static func prepare(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], changed: [ColumnAddress: [Int: Data]],
        check: () throws -> Void
    ) throws -> Update {
        var update = Update()
        for address in changed.keys.sorted() {
            guard let old = before[address], let current = after[address], old.light != nil else { continue }
            let previousCount = update.points.count
            for y in changed[address]!.keys.sorted() {
                try check()
                let mask = changed[address]![y]!
                guard mask.count == 512 else { throw WorldError.invalid("Invalid local lighting change mask") }
                let sampler = validSampler(in: current, section: y)
                for index in 0..<4096 where mask[index >> 3] & (1 << (index & 7)) != 0 {
                    let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + (index >> 4 & 15))
                    let previous = old.sections[y]?.state(index & 15, index >> 8, index >> 4 & 15) ?? .air
                    let replacement = current.sections[y]?.state(index & 15, index >> 8, index >> 4 & 15) ?? .air
                    guard previous != replacement else { continue }
                    guard sampler != nil,
                        let oldProperties = update.properties.resolve(previous, version: old.dataVersion),
                        let newProperties = update.properties.resolve(replacement, version: current.dataVersion)
                    else {
                        update.issues.insert(address)
                        continue
                    }
                    guard oldProperties != newProperties else { continue }
                    update.points.insert(point)
                    guard update.points.count <= 131_072 else {
                        throw WorldError.invalid("Local lighting exceeds 131,072 changed cells. Use a smaller edit; no blocks were changed")
                    }
                    if !newProperties.transmitsAtLeast(as: oldProperties) {
                        update.skyRemoval.insert(point)
                        update.blockRemoval.insert(point)
                    }
                    if newProperties.emission < oldProperties.emission { update.blockRemoval.insert(point) }
                }
            }
            if update.points.count != previousCount { update.columns.insert(address) }
        }
        return update
    }

    package static func calculate(
        _ update: Update, after: [ColumnAddress: ChunkColumn], height: WorldHeight?, check: () throws -> Void
    ) throws -> [ColumnAddress: Patch] {
        let bounds =
            height
            ?? {
                let sections = after.values.flatMap { Array($0.sections.keys) + Array(($0.light ?? [:]).keys) }
                let minimum = (sections.min() ?? 0) * 16
                let maximum = ((sections.max() ?? 0) + 1) * 16
                return WorldHeight(minimum: minimum, height: maximum - minimum)
            }()
        var engine = Engine(columns: after, height: bounds, issues: update.issues, blockProperties: update.properties)
        if !update.points.isEmpty {
            try engine.propagate(from: update.points, invalidating: update.skyRemoval, sky: true, check: check)
            try engine.propagate(from: update.points, invalidating: update.blockRemoval, sky: false, check: check)
        }
        return try engine.patches(check: check)
    }

    private static func validSampler(in column: ChunkColumn, section: Int) -> SavedLightSampler? {
        guard column.isFullyGenerated, let sampler = column.savedLight(in: section) else { return nil }
        switch sampler {
        case .section(let light), .inherited(let light):
            guard [light.sky, light.block].allSatisfy({ $0 == nil || $0?.count == 2048 }) else { return nil }
        case .sky: break
        }
        return sampler
    }

    fileprivate struct PropertyCache: Sendable {
        private var known: [Int: [BlockState: JavaBlockLight.Properties]] = [:]
        private var unknown: [Int: Set<BlockState>] = [:]

        mutating func resolve(_ state: BlockState, version: Int) -> JavaBlockLight.Properties? {
            if let existing = known[version]?[state] { return existing }
            if unknown[version]?.contains(state) == true { return nil }
            do {
                let value = try JavaBlockLight.properties(state, dataVersion: version)
                known[version, default: [:]][state] = value
                return value
            } catch {
                unknown[version, default: []].insert(state)
                return nil
            }
        }
    }

    private struct Page: Hashable {
        let column: ColumnAddress
        let y: Int
        init(_ point: BlockPosition) {
            column = point.column
            y = point.section
        }
    }

    private final class Samples {
        let page: SectionPage?
        let properties: [JavaBlockLight.Properties?]
        var values: [UInt8]
        var changed = false

        init(page: SectionPage?, properties: [JavaBlockLight.Properties?], sampler: SavedLightSampler) {
            self.page = page
            self.properties = properties
            values = (0..<4096).map { sampler.sample($0) }
        }

        func packed(sky: Bool) -> Data {
            var result = Data(count: 2048)
            let shift = sky ? 4 : 0
            for index in 0..<2048 { result[index] = values[index * 2] >> shift & 15 | (values[index * 2 + 1] >> shift & 15) << 4 }
            return result
        }
    }

    private struct Entry {
        let point: BlockPosition
        let level: UInt8
    }

    private struct Engine {
        let columns: [ColumnAddress: ChunkColumn]
        let height: WorldHeight?
        var samples: [Page: Samples] = [:]
        var missing = Set<Page>()
        var issues = Set<ColumnAddress>()
        var blockProperties: PropertyCache
        var steps = 0

        mutating func reportUnknown(at address: ColumnAddress) { issues.insert(address) }

        mutating func properties(at point: BlockPosition) -> JavaBlockLight.Properties? {
            guard let section = section(at: point) else { return nil }
            return section.properties[section.page.map { Int($0.indices[point.index]) } ?? 0]
        }

        mutating func section(at point: BlockPosition) -> Samples? {
            let key = Page(point)
            if let existing = samples[key] { return existing }
            guard !missing.contains(key) else { return nil }
            guard let column = columns[key.column], let sampler = LightPropagation.validSampler(in: column, section: key.y) else {
                missing.insert(key)
                if columns[key.column] != nil { reportUnknown(at: key.column) }
                return nil
            }
            let page = column.sections[key.y]
            let palette = (page?.palette ?? [.air]).map { blockProperties.resolve($0, version: column.dataVersion) }
            let result = Samples(page: page, properties: palette, sampler: sampler)
            samples[key] = result
            return result
        }

        mutating func level(at point: BlockPosition, sky: Bool) -> UInt8? {
            section(at: point).map { $0.values[point.index] >> (sky ? 4 : 0) & 15 }
        }

        func contains(_ point: BlockPosition) -> Bool {
            guard let height else { return true }
            return point.y >= height.minimum && point.y < height.maximum
        }

        mutating func set(_ level: UInt8, at point: BlockPosition, sky: Bool) {
            guard contains(point), let section = section(at: point) else { return }
            let previous = section.values[point.index]
            let value = sky ? (previous & 15 | level << 4) : (previous & 0xf0 | level)
            guard value != previous else { return }
            section.values[point.index] = value
            section.changed = true
        }

        mutating func checkpoint(_ check: () throws -> Void) throws {
            steps += 1
            if steps & 511 == 0 { try check() }
            guard steps <= 4_194_304 else {
                throw WorldError.invalid("Local lighting exceeds the edit working limit. Use a smaller edit; no blocks were changed")
            }
        }

        mutating func propagate(from points: Set<BlockPosition>, invalidating: Set<BlockPosition>, sky: Bool, check: () throws -> Void) throws {
            var decreasing: [Entry] = []
            var seeds = points
            for point in points.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
                try checkpoint(check)
                guard let level = level(at: point, sky: sky), properties(at: point) != nil else {
                    reportUnknown(at: point.column)
                    continue
                }
                if invalidating.contains(point) {
                    set(0, at: point, sky: sky)
                    if level > 0 { decreasing.append(Entry(point: point, level: level)) }
                }
                for direction in BlockDirection.faces { seeds.insert(point + direction.vector) }
            }
            var cursor = 0
            while cursor < decreasing.count {
                try checkpoint(check)
                let entry = decreasing[cursor]
                cursor += 1
                for direction in BlockDirection.faces {
                    let next = entry.point + direction.vector
                    guard contains(next), let level = level(at: next, sky: sky), level > 0 else { continue }
                    guard properties(at: next) != nil else {
                        reportUnknown(at: next.column)
                        continue
                    }
                    let reach = sky && entry.level == 15 && direction == .down ? 15 : entry.level - 1
                    if level <= reach {
                        set(0, at: next, sky: sky)
                        decreasing.append(Entry(point: next, level: level))
                        seeds.insert(next)
                    } else {
                        seeds.insert(next)
                    }
                }
                if cursor >= 4096 && cursor * 2 >= decreasing.count {
                    decreasing.removeFirst(cursor)
                    cursor = 0
                }
            }
            var increasing: [Entry] = []
            for point in seeds.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
                try checkpoint(check)
                guard let value = level(at: point, sky: sky), let state = properties(at: point) else { continue }
                let level = sky ? value : max(value, state.emission)
                if level > value { set(level, at: point, sky: sky) }
                if level > 0 { increasing.append(Entry(point: point, level: level)) }
            }
            cursor = 0
            while cursor < increasing.count {
                try checkpoint(check)
                let entry = increasing[cursor]
                cursor += 1
                guard level(at: entry.point, sky: sky) == entry.level, let source = properties(at: entry.point) else { continue }
                for direction in BlockDirection.faces {
                    let next = entry.point + direction.vector
                    guard contains(next), let old = level(at: next, sky: sky) else { continue }
                    let minimumLoss: UInt8 = sky && entry.level == 15 && direction == .down ? 0 : 1
                    guard entry.level > minimumLoss, entry.level - minimumLoss > old else { continue }
                    guard let target = properties(at: next) else {
                        reportUnknown(at: next.column)
                        continue
                    }
                    let loss = max(minimumLoss, target.opacity)
                    guard entry.level > loss, !source.occludes(target, towards: direction) else { continue }
                    let new = entry.level - loss
                    guard new > old else { continue }
                    set(new, at: next, sky: sky)
                    increasing.append(Entry(point: next, level: new))
                }
                if cursor >= 4096 && cursor * 2 >= increasing.count {
                    increasing.removeFirst(cursor)
                    cursor = 0
                }
            }
        }

        func patches(check: () throws -> Void) throws -> [ColumnAddress: Patch] {
            var result: [ColumnAddress: Patch] = [:]
            for (key, section) in samples where section.changed {
                try check()
                guard let original = columns[key.column]!.savedLight(in: key.y),
                    (0..<4096).contains(where: { original.sample($0) != section.values[$0] })
                else { continue }
                let sky = section.packed(sky: true)
                let block = section.packed(sky: false)
                let hasSky = columns[key.column]!.light!.values.contains { $0.sky != nil } || section.values.contains { $0 & 0xf0 != 0 }
                result[key.column, default: Patch()].sections[key.y] = SavedLightSection(sky: hasSky ? sky : nil, block: block)
            }
            for address in issues {
                result[address, default: Patch()].issues = [
                    "Local lighting is incomplete in chunk \(address.x), \(address.z): some saved samples or native block properties are unavailable."
                ]
            }
            return result
        }
    }
}
