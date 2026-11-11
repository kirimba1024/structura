import Foundation
import Minecraft
import WorldModel

package enum LegacySchematic {
    package static func read(_ root: NBT) throws -> BlockClipboard {
        guard root["Materials"]?.text == "Alpha", let x = root["Width"]?.integer, let y = root["Height"]?.integer, let z = root["Length"]?.integer,
            case .bytes(let blocks)? = root["Blocks"], case .bytes(let metadata)? = root["Data"]
        else { throw WorldError.invalid("Expected an Alpha numeric schematic") }
        let size = SIMD3(x & 65535, y & 65535, z & 65535)
        let count = try StructureFormat.volume(size)
        guard blocks.count == count, metadata.count == count else { throw WorldError.invalid("Legacy schematic arrays have the wrong size") }
        let high: Data
        if let field = root["AddBlocks"] {
            guard case .bytes(let bytes) = field else { throw WorldError.invalid("Extended legacy block IDs must be a byte array") }
            high = bytes
        } else {
            high = Data()
        }
        guard high.isEmpty || high.count == (count + 1) / 2 else { throw WorldError.invalid("Invalid extended block IDs") }
        let context = try LegacyBlockContext(root)
        let highFirst = root["SchematicaMapping"] != nil || root["BlockIDs"] != nil || root["Biomes"] != nil || root["Icon"] != nil
        var palette: [BlockState] = []
        var lookup: [Int: UInt32] = [:]
        var stateIDs: [BlockState: UInt32] = [:]
        var indices: [UInt32] = []
        func intern(_ state: BlockState) -> UInt32 {
            if let index = stateIDs[state] { return index }
            let index = UInt32(palette.count)
            palette.append(state)
            stateIDs[state] = index
            return index
        }
        func numericID(_ i: Int) -> Int {
            let shift = (highFirst ? 1 - i % 2 : i % 2) * 4
            let upper = high.isEmpty ? 0 : Int(high[i / 2] >> shift & 15)
            return Int(blocks[i]) | upper << 8
        }
        indices.reserveCapacity(count)
        for i in 0..<count {
            let id = numericID(i)
            let data = Int(metadata[i])
            guard data < 16 else { throw WorldError.invalid("Invalid legacy block metadata") }
            let key = id * 16 + data
            if lookup[key] == nil { lookup[key] = intern(try context.state(id, data: data)) }
            indices.append(lookup[key]!)
        }
        let layer = size.x * size.z
        for i in 0..<count {
            guard let id = context.canonicalID(numericID(i)) else { continue }
            guard doorIDs.contains(id) || id == 175 else { continue }
            let upper = metadata[i] & 8 != 0
            let y = i / layer
            let mateY = y + (upper ? -1 : 1)
            let mate = i + (upper ? -layer : layer)
            guard (0..<size.y).contains(mateY), context.canonicalID(numericID(mate)) == id, (metadata[mate] & 8 != 0) != upper else {
                indices[i] = intern(context.unresolved(numericID(i), data: Int(metadata[i])))
                continue
            }
            if upper { continue }
            let lower = palette[Int(indices[i])]
            let top = palette[Int(indices[mate])]
            var properties = lower.properties
            if id != 175 {
                properties["hinge"] = top.properties["hinge"]
                properties["powered"] = top.properties["powered"]
            }
            properties["half"] = "lower"
            indices[i] = intern(BlockState(name: lower.name, properties: properties))
            properties["half"] = "upper"
            indices[mate] = intern(BlockState(name: lower.name, properties: properties))
        }
        if palette.contains(where: { $0.name.hasSuffix("_leaves") }) {
            func neighbors(_ i: Int) -> [Int] {
                let x = i % size.x
                let z = i / size.x % size.z
                let y = i / layer
                var result: [Int] = []
                if x > 0 { result.append(i - 1) }
                if x + 1 < size.x { result.append(i + 1) }
                if z > 0 { result.append(i - size.x) }
                if z + 1 < size.z { result.append(i + size.x) }
                if y > 0 { result.append(i - layer) }
                if y + 1 < size.y { result.append(i + layer) }
                return result
            }
            func update(_ i: Int, distance: Int) -> Bool {
                let state = palette[Int(indices[i])]
                guard state.name.hasSuffix("_leaves"), (Int(state.properties["distance"] ?? "7") ?? 7) > distance else { return false }
                var properties = state.properties
                properties["distance"] = String(distance)
                indices[i] = intern(BlockState(name: state.name, properties: properties))
                return true
            }
            var frontier: [Int] = []
            for i in 0..<count where [17, 162].contains(context.canonicalID(numericID(i)) ?? -1) {
                for n in neighbors(i) where update(n, distance: 1) { frontier.append(n) }
            }
            for distance in 2...6 {
                var next: [Int] = []
                for i in frontier { for n in neighbors(i) where update(n, distance: distance) { next.append(n) } }
                frontier = next
                if frontier.isEmpty { break }
            }
        }
        let objects = try (root["TileEntities"]?.compounds("TileEntities") ?? []).map { node -> BlockEntity in
            let coordinates = ["x", "y", "z"].compactMap { node[$0]?.integer }
            guard coordinates.count == 3 else { throw WorldError.invalid("Invalid legacy block entity position") }
            let point = BlockPosition(x: coordinates[0], y: coordinates[1], z: coordinates[2])
            guard let i = BlockVolumeIndex.index(point, size: size) else { throw WorldError.invalid("Legacy block entity lies outside its structure") }
            if LegacyObjectNBT.isForeignBlock(node) {
                indices[i] = intern(context.unresolved(numericID(i), data: Int(metadata[i]), blockEntity: node["id"]?.text))
            } else if context.canonicalID(numericID(i)) == 144 {
                indices[i] = intern(try context.head(numericID(i), data: Int(metadata[i]), object: node))
            }
            return BlockEntity(position: point, data: try LegacyObjectNBT.block(node, state: palette[Int(indices[i])])).moved(to: point)
        }
        let entities = try LegacyObjectNBT.entities(root, size: size)
        var used = [Bool](repeating: false, count: palette.count)
        for index in indices { used[Int(index)] = true }
        var remap = [UInt32](repeating: 0, count: palette.count)
        var compact: [BlockState] = []
        for i in palette.indices where used[i] {
            remap[i] = UInt32(compact.count)
            compact.append(palette[i])
        }
        for i in indices.indices { indices[i] = remap[Int(indices[i])] }
        let value = BlockClipboard(
            dataVersion: MinecraftTarget.dataVersion, size: size, palette: compact, indices: indices, objects: objects, entities: entities)
        try value.validate()
        return value
    }

    private static let doorIDs: Set<Int> = [64, 71, 193, 194, 195, 196, 197]
    private enum PairKind: Equatable, Sendable { case door, plant }
    private struct PairFamily: Sendable {
        let id: Int
        let kind: PairKind
    }
    private static let families: Result<[String: PairFamily], Error> = translations.map { values in
        var result: [String: PairFamily] = [:]
        for (key, state) in values {
            let id = key / 16
            if doorIDs.contains(id) {
                result[state.name] = PairFamily(id: id, kind: .door)
            } else if id == 175 {
                result[state.name] = PairFamily(id: id, kind: .plant)
            }
        }
        return result
    }

    package static let translations: Result<[Int: BlockState], Error> = Result {
        guard let file = Bundle.module.url(forResource: "LegacyStates", withExtension: "json") else {
            throw WorldError.invalid("Legacy state table is missing")
        }
        let values = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        return try Dictionary(
            uniqueKeysWithValues: values.map { key, value in
                guard let id = Int(key) else { throw WorldError.invalid("Invalid legacy state table") }
                return (id, try BlockState(identifier: value))
            })
    }

    private static let reverse: Result<[BlockState: Int], Error> = translations.map { values in
        Dictionary(values.map { ($0.value, $0.key) }, uniquingKeysWith: min)
    }

    package static func state(_ id: Int, data: Int) throws -> BlockState {
        guard (0..<4096).contains(id), (0..<16).contains(data), let state = try translations.get()[id * 16 + data] else {
            throw WorldError.invalid("No verified legacy translation for numeric block \(id):\(data)")
        }
        return state
    }

    package static func root(_ value: BlockClipboard) throws -> NBT {
        try value.validate()
        guard value.objects.isEmpty, value.entities?.isEmpty != false else {
            throw WorldError.invalid("Legacy export cannot preserve modern entity NBT; use NBT or Sponge")
        }
        guard !value.indices.contains(BlockClipboard.omitted), value.size.x <= 32767, value.size.z <= 32767 else {
            throw WorldError.invalid("Legacy schematics require a dense selection with dimensions below 32,768")
        }
        let reverse = try reverse.get()
        let translations = try translations.get()
        let families = try families.get()
        let normalized = try value.palette.map { try BlockCatalog.resolve($0.identifier) }
        let encoded = try normalized.map { state in
            try legacyKey(state, family: families[state.name], translations: translations, reverse: reverse)
        }
        let ids = try value.indices.enumerated().map { index, paletteIndex in
            let state = normalized[Int(paletteIndex)]
            if families[state.name] != nil { try validatePair(state, at: index, in: value, palette: normalized) }
            return encoded[Int(paletteIndex)]
        }
        let blocks = Data(ids.map { UInt8(($0 >> 4) & 255) })
        let data = Data(ids.map { UInt8($0 & 15) })
        var high = Data(repeating: 0, count: (ids.count + 1) / 2)
        for (i, id) in ids.enumerated() { high[i / 2] |= UInt8(id >> 12) << (i % 2 * 4) }
        var fields: [String: NBT] = [
            "Materials": .string("Alpha"), "Width": .short(Int16(value.size.x)), "Height": .short(Int16(value.size.y)), "Length": .short(Int16(value.size.z)),
            "Blocks": .bytes(blocks), "Data": .bytes(data), "TileEntities": .list(type: 10, []), "Entities": .list(type: 10, []),
        ]
        if high.contains(where: { $0 != 0 }) { fields["AddBlocks"] = .bytes(high) }
        let root = NBT.compound(fields)
        if normalized.contains(where: { $0.name.hasSuffix("_leaves") }) {
            let canonical = BlockClipboard(dataVersion: value.dataVersion, size: value.size, palette: normalized, indices: value.indices, objects: [])
            guard try sameBlocks(canonical, read(root)) else {
                throw WorldError.invalid("Legacy leaf distances cannot be reconstructed from the selected logs and leaves")
            }
        }
        return root
    }

    package static func sameBlocks(_ before: BlockClipboard, _ after: BlockClipboard) -> Bool {
        guard before.size == after.size, before.indices.count == after.indices.count else { return false }
        if before.palette == after.palette { return before.indices == after.indices }
        let destination = Dictionary(after.palette.enumerated().map { ($0.element, UInt32($0.offset)) }, uniquingKeysWith: { first, _ in first })
        let remap = before.palette.map { destination[$0] }
        return zip(before.indices, after.indices).allSatisfy { left, right in
            if left == BlockClipboard.omitted || right == BlockClipboard.omitted { return left == right }
            return Int(left) < remap.count && remap[Int(left)] == right
        }
    }

    private static func legacyKey(_ state: BlockState, family: PairFamily?, translations: [Int: BlockState], reverse: [BlockState: Int]) throws -> Int {
        let invalid = WorldError.invalid("Legacy schematic cannot represent \(state.identifier) exactly")
        if state.name.hasSuffix("_leaves") {
            var properties = state.properties
            properties["distance"] = "7"
            guard let key = reverse[BlockState(name: state.name, properties: properties)] else { throw invalid }
            return key
        }
        guard let family else {
            guard let key = reverse[state] else { throw invalid }
            return key
        }
        guard let half = state.properties["half"], ["lower", "upper"].contains(half) else { throw invalid }
        let ignored: Set<String> = family.kind == .door ? (half == "lower" ? ["hinge", "powered"] : ["facing", "open"]) : []
        let properties = state.properties.filter { !ignored.contains($0.key) }
        for metadata in 0..<16 {
            let key = family.id * 16 + metadata
            guard let candidate = translations[key], candidate.properties["half"] == half,
                candidate.name == state.name || family.kind == .plant && half == "upper",
                candidate.properties.filter({ !ignored.contains($0.key) }) == properties
            else { continue }
            return key
        }
        throw invalid
    }

    private static func validatePair(_ state: BlockState, at index: Int, in value: BlockClipboard, palette: [BlockState]) throws {
        let upper = state.properties["half"] == "upper"
        let layer = value.size.x * value.size.z
        let y = index / layer
        let mateY = y + (upper ? -1 : 1)
        let invalid = WorldError.invalid("Legacy paired block at \(index%value.size.x), \(y), \(index/value.size.x%value.size.z) needs a consistent other half")
        guard (0..<value.size.y).contains(mateY) else { throw invalid }
        let mate = palette[Int(value.indices[index + (upper ? -layer : layer)])]
        guard mate.name == state.name, mate.properties["half"] == (upper ? "lower" : "upper"),
            mate.properties.filter({ $0.key != "half" }) == state.properties.filter({ $0.key != "half" })
        else { throw invalid }
    }
}
