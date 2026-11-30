import Foundation
import Minecraft
import WorldModel

package enum LitematicFormat {
    package struct RegionChoiceRequired: LocalizedError, Sendable {
        package let names: [String]
        let reason: String
        package var errorDescription: String? { reason }
    }

    package struct Region {
        package let name: String
        package let root: NBT
        package let position: SIMD3<Int>
        package let signedSize: SIMD3<Int>
        package var size: SIMD3<Int> { SIMD3(abs(signedSize.x), abs(signedSize.y), abs(signedSize.z)) }
        package var minimum: SIMD3<Int> { position &+ SIMD3(min(0, signedSize.x + 1), min(0, signedSize.y + 1), min(0, signedSize.z + 1)) }
        package init(name: String, root: NBT, position: SIMD3<Int>, signedSize: SIMD3<Int>) {
            self.name = name
            self.root = root
            self.position = position
            self.signedSize = signedSize
        }
    }

    package static func regions(_ root: NBT, named: String? = nil) throws -> [Region] {
        guard let version = root["Version"]?.integer, (5...7).contains(version),
            let dataVersion = root["MinecraftDataVersion"]?.integer, dataVersion > 0,
            case .compound(let values)? = root["Regions"], !values.isEmpty, values.count <= 4096
        else { throw WorldError.invalid("Invalid Litematic header") }
        if let named, values[named] == nil { throw WorldError.invalid("Litematic region not found: \(named)") }
        return try (named.map { [$0] } ?? values.keys.sorted()).map { name in
            let region = values[name]!
            let position = try vector(region["Position"])
            let size = try vector(region["Size"])
            guard size.x != 0, size.y != 0, size.z != 0 else { throw WorldError.invalid("Empty Litematic region") }
            let value = Region(name: name, root: region, position: position, signedSize: size)
            _ = try StructureFormat.volume(value.size)
            return value
        }
    }

    package static func read(_ root: NBT, region: String? = nil) throws -> BlockClipboard {
        let scope = try StructureReferenceScope.read(root)
        let regions = try regions(root, named: region)
        let low = minimum(regions)
        let high = regions.reduce(low) { a, r in
            let p = r.minimum &+ r.size
            return SIMD3(max(a.x, p.x), max(a.y, p.y), max(a.z, p.z))
        }
        let size = high &- low
        let count: Int
        do {
            count = try StructureFormat.volume(size)
        } catch {
            guard regions.count > 1 else { throw error }
            throw RegionChoiceRequired(names: regions.map(\.name), reason: error.localizedDescription)
        }
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: count)
        var palette: [BlockState] = []
        var lookup: [BlockState: UInt32] = [:]
        var objects: [BlockEntity] = []
        var entities: [NBT] = []
        for region in regions {
            let states = try (region.root["BlockStatePalette"]?.compounds("BlockStatePalette") ?? []).map(StructureFormat.state)
            guard !states.isEmpty, states.count <= 65536, case .longs(let words)? = region.root["BlockStates"] else {
                throw WorldError.invalid("Invalid Litematic palette or packed states")
            }
            let bits = max(2, Int.bitWidth - (states.count - 1).leadingZeroBitCount)
            let volume = try StructureFormat.volume(region.size)
            guard words.count == (volume * bits + 63) / 64 else { throw WorldError.invalid("Invalid Litematic packed length") }
            let remap = states.map { state -> UInt32 in
                if let id = lookup[state] { return id }
                let id = UInt32(palette.count)
                lookup[state] = id
                palette.append(state)
                return id
            }
            let delta = region.minimum &- low
            for i in 0..<volume {
                let id = paletteIndex(at: i, words: words, bits: bits)
                guard states.indices.contains(id) else { throw WorldError.invalid("Litematic palette index is out of range") }
                let p = SIMD3(i % region.size.x, i / (region.size.x * region.size.z), i / region.size.x % region.size.z) &+ delta
                let target = p.x + p.z * size.x + p.y * size.x * size.z
                guard indices[target] == BlockClipboard.omitted else {
                    throw RegionChoiceRequired(names: regions.map(\.name), reason: "Litematic regions overlap. Choose a named region.")
                }
                indices[target] = remap[id]
            }
            for node in try region.root["TileEntities"]?.compounds("TileEntities") ?? [] {
                let p = try vector(node)
                guard p.x >= 0, p.y >= 0, p.z >= 0, p.x < region.size.x, p.y < region.size.y, p.z < region.size.z else {
                    throw WorldError.invalid("Litematic block entity is outside its region")
                }
                objects.append(
                    try BlockEntity(position: BlockPosition(x: p.x, y: p.y, z: p.z), data: node).translated(
                        by: BlockPosition(x: delta.x, y: delta.y, z: delta.z), dataVersion: root["MinecraftDataVersion"]?.integer))
            }
            let nodes = try region.root["Entities"]?.compounds("Entities") ?? []
            entities += try EntityTree.translated(
                nodes, by: SIMD3<Double>(region.position &- low), dataVersion: root["MinecraftDataVersion"]?.integer, scope: scope)
        }
        let value = BlockClipboard(
            dataVersion: root["MinecraftDataVersion"]!.integer!, size: size, palette: palette, indices: indices, objects: objects,
            entities: entities.isEmpty ? nil : entities, entityScope: scope)
        try value.validate()
        return value
    }

    package static func root(_ clipboard: BlockClipboard) throws -> NBT {
        try clipboard.validate()
        let region = try regionRoot(clipboard)
        let totalBlocks = clipboard.indices.reduce(into: 0) { count, index in
            if index != BlockClipboard.omitted, !clipboard.palette[Int(index)].isAir { count += 1 }
        }
        return StructureReferenceScope.applying(
            to: .compound([
                "Version": .int(6), "SubVersion": .int(1), "MinecraftDataVersion": .int(Int32(clipboard.dataVersion)),
                "Metadata": .compound([
                    "Name": .string("Structura"), "Author": .string(""), "RegionCount": .int(1), "TotalVolume": .int(Int32(clipboard.indices.count)),
                    "TotalBlocks": .int(Int32(totalBlocks)), "EnclosingSize": position(clipboard.size),
                ]),
                "Regions": .compound(["Selection": region]),
            ]), scope: clipboard.anchorScope)
    }

    package static func updating(
        _ original: NBT, with clipboard: BlockClipboard, region named: String? = nil, offset: SIMD3<Int> = .zero, layout: LitematicLayout? = nil
    ) throws -> NBT {
        try clipboard.validate()
        let currentRegions = try regions(original, named: named)
        let regions = try layout?.regions(in: original, named: named) ?? currentRegions
        let resizable = regions.count == 1 || named != nil
        guard (0..<3).allSatisfy({ Int32(exactly: offset[$0]) != nil && (resizable || offset[$0] <= 0 && offset[$0] >= -clipboard.size[$0]) }) else {
            throw WorldError.invalid("Growth must contain all existing regions")
        }
        let origin = minimum(regions)
        guard case .compound(var root) = original, case .compound(var fields)? = root["Regions"] else { throw WorldError.invalid("Invalid Litematic root") }
        let oldHigh = regions.reduce(SIMD3<Int>.zero) { a, r in
            let p = r.minimum &- origin &+ r.size
            return SIMD3(max(a.x, p.x), max(a.y, p.y), max(a.z, p.z))
        }
        let oldLow = SIMD3<Int>.zero &- offset
        let high = oldHigh &- offset
        guard
            resizable
                || oldLow.x >= 0 && oldLow.y >= 0 && oldLow.z >= 0 && high.x <= clipboard.size.x && high.y <= clipboard.size.y && high.z <= clipboard.size.z
        else {
            throw WorldError.invalid("Growth must contain all existing regions")
        }
        func extract(_ low: SIMD3<Int>, _ size: SIMD3<Int>, entities: [NBT]) throws -> BlockClipboard {
            var indices: [UInt32] = []
            for y in 0..<size.y {
                for z in 0..<size.z {
                    for x in 0..<size.x {
                        let p = SIMD3(x, y, z) &+ low
                        let id = clipboard.indices[p.x + p.z * clipboard.size.x + p.y * clipboard.size.x * clipboard.size.z]
                        indices.append(id)
                    }
                }
            }
            let selection = BlockSelection(
                BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: low.x + size.x - 1, y: low.y + size.y - 1, z: low.z + size.z - 1))
            let objects = try clipboard.objects.filter { selection.contains($0.position) }.map {
                try $0.translated(by: BlockPosition(x: -low.x, y: -low.y, z: -low.z), dataVersion: clipboard.dataVersion)
            }
            let entities = try EntityTree.translated(
                entities, by: -SIMD3<Double>(low), dataVersion: clipboard.dataVersion, scope: clipboard.anchorScope)
            return BlockClipboard(
                dataVersion: clipboard.dataVersion, size: size, palette: clipboard.palette, indices: indices, objects: objects, entities: entities,
                entityScope: clipboard.anchorScope)
        }
        if regions.count == 1 || named != nil {
            let region = regions[0]
            let low = origin &+ offset
            let signed = SIMD3(
                region.signedSize.x < 0 ? -clipboard.size.x : clipboard.size.x,
                region.signedSize.y < 0 ? -clipboard.size.y : clipboard.size.y,
                region.signedSize.z < 0 ? -clipboard.size.z : clipboard.size.z)
            let anchor = low &+ SIMD3(signed.x < 0 ? clipboard.size.x - 1 : 0, signed.y < 0 ? clipboard.size.y - 1 : 0, signed.z < 0 ? clipboard.size.z - 1 : 0)
            guard (0..<3).allSatisfy({ Int32(exactly: low[$0]) != nil && Int32(exactly: low[$0] + clipboard.size[$0] - 1) != nil }) else {
                throw WorldError.invalid("Litematic bounds exceed its coordinate range")
            }
            var local = clipboard
            local.entities = try EntityTree.translated(
                clipboard.entities ?? [], by: SIMD3<Double>(low &- anchor), dataVersion: clipboard.dataVersion, scope: clipboard.anchorScope)
            guard case .compound(var value) = region.root, case .compound(let generated) = try regionRoot(local, preserving: region.root)
            else { throw WorldError.invalid("Invalid Litematic region") }
            for (key, item) in generated { value[key] = item }
            let translation = region.minimum &- low
            let cropped = (0..<3).contains { low[$0] > region.minimum[$0] || low[$0] + clipboard.size[$0] < region.minimum[$0] + region.size[$0] }
            if translation != .zero || cropped {
                for key in ["PendingBlockTicks", "PendingFluidTicks"] {
                    if let ticks = value[key] { value[key] = try translatedTicks(ticks, by: translation, name: key, size: cropped ? clipboard.size : nil) }
                }
            }
            value["Position"] = position(anchor)
            value["Size"] = position(signed)
            fields[region.name] = .compound(value)
            root["Regions"] = .compound(fields)
            return try metadata(root)
        }
        let occupied = regions.map { ($0.minimum &- origin &- offset, $0.size) }
        let additions = try LitematicCoverage.additions(clipboard, occupied: occupied)
        let targets = (occupied + additions).map { low, size in
            BlockSelection(BlockPosition.zero + low, BlockPosition.zero + (low &+ size &- SIMD3(repeating: 1)))
        }
        let indicesByName = Dictionary(uniqueKeysWithValues: regions.enumerated().map { (NBTString($0.element.name), $0.offset) })
        var indicesByPosition: [SIMD3<Int>: Int] = [:]
        for (index, target) in targets.enumerated() {
            guard indicesByPosition.updateValue(index, forKey: SIMD3(target.lower.x, target.lower.y, target.lower.z)) == nil else {
                throw WorldError.invalid("Litematic regions overlap; choose a named region")
            }
        }
        func target(_ current: Region) -> Int? {
            let low = current.minimum &- origin &- offset
            guard let index = indicesByPosition[low], targets[index].dimensions == current.size else { return nil }
            return index
        }
        var retained: [Int: Region] = [:]
        for current in currentRegions where indicesByName[NBTString(current.name)] == nil {
            if let index = target(current) {
                guard retained.updateValue(current, forKey: index) == nil else { throw WorldError.invalid("Litematic extension regions overlap") }
            } else if !canRegenerate(current) {
                throw WorldError.invalid("A Litematic extension has extra metadata and cannot be reshaped without loss")
            }
            fields.removeValue(forKey: current.name)
        }
        var owners: [Int] = []
        var exact: [NBT: [Int]] = [:]
        var identities: [EntityIdentity: [Int]] = [:]
        for region in currentRegions {
            guard let index = indicesByName[NBTString(region.name)] ?? target(region) else { continue }
            let previous = try EntityTree.translated(
                region.root["Entities"]?.compounds("Entities") ?? [], by: SIMD3<Double>(region.position &- origin &- offset),
                dataVersion: clipboard.dataVersion, scope: clipboard.anchorScope)
            for node in previous {
                let record = owners.count
                owners.append(index)
                exact[node, default: []].append(record)
                if let identity = EntityIdentity(node) { identities[identity, default: []].append(record) }
            }
        }
        var consumed = Set<Int>()
        func take<Key: Hashable>(_ key: Key, from records: inout [Key: [Int]]) -> Int? {
            while let record = records[key]?.popLast() {
                if consumed.insert(record).inserted { return owners[record] }
            }
            return nil
        }
        var entities = [[NBT]](repeating: [], count: targets.count)
        for node in clipboard.entities ?? [] {
            let previous = take(node, from: &exact) ?? EntityIdentity(node).flatMap { take($0, from: &identities) }
            let point = try EntityTree.block(node)
            let owner = previous ?? targets.firstIndex { $0.contains(point) } ?? 0
            entities[owner].append(node)
        }
        for (index, region) in regions.enumerated() {
            let delta = region.minimum &- origin &- offset
            var local = try extract(delta, region.size, entities: entities[index])
            local.entities = try EntityTree.translated(
                local.entities ?? [], by: SIMD3<Double>(region.minimum &- region.position), dataVersion: clipboard.dataVersion, scope: clipboard.anchorScope)
            guard case .compound(var value) = region.root, case .compound(let generated) = try regionRoot(local, preserving: region.root) else {
                throw WorldError.invalid("Invalid Litematic region")
            }
            for key in ["BlockStatePalette", "BlockStates", "TileEntities", "Entities"] { value[key] = generated[key] }
            value["Position"] = position(region.position)
            value["Size"] = position(region.signedSize)
            fields[region.name] = .compound(value)
        }
        var usedNames = Set(fields.keys.map { NBTString($0) })
        usedNames.formUnion(retained.values.map { NBTString($0.name) })
        for (index, addition) in additions.enumerated() {
            let (low, span) = addition
            let previous = retained[regions.count + index]
            var local = try extract(low, span, entities: entities[regions.count + index])
            if let previous {
                local.entities = try EntityTree.translated(
                    local.entities ?? [], by: SIMD3<Double>(previous.minimum &- previous.position), dataVersion: clipboard.dataVersion,
                    scope: clipboard.anchorScope)
            }
            guard case .compound(let generated) = try regionRoot(local, preserving: previous?.root) else {
                throw WorldError.invalid("Invalid extension region")
            }
            var value = NBTCompound([:])
            if let previous {
                guard case .compound(let fields) = previous.root else { throw WorldError.invalid("Invalid extension region") }
                value = fields
            }
            for (key, item) in generated { value[key] = item }
            value["Position"] = position(previous?.position ?? (origin &+ offset &+ low))
            value["Size"] = position(previous?.signedSize ?? span)
            var name = previous?.name ?? "Structura extension"
            var suffix = 1
            while previous == nil && usedNames.contains(NBTString(name)) {
                name = "Structura extension \(suffix)"
                suffix += 1
            }
            usedNames.insert(NBTString(name))
            fields[name] = .compound(value)
            guard fields.count <= 4096 else { throw WorldError.invalid("Litematic edits exceed 4096 regions; save the selection as NBT") }
        }
        root["Regions"] = .compound(fields)
        return try metadata(root)
    }

    private static func canRegenerate(_ region: Region) -> Bool {
        guard case .compound(let fields) = region.root,
            Set(fields.keys).isSubset(of: ["Position", "Size", "BlockStatePalette", "BlockStates", "TileEntities", "Entities"])
        else { return false }
        return (fields["BlockStatePalette"]?.items ?? []).allSatisfy { node in
            guard case .compound(let fields) = node else { return false }
            return Set(fields.keys).isSubset(of: ["Name", "Properties"])
        }
    }

    private static func translatedTicks(_ ticks: NBT, by delta: SIMD3<Int>, name: String, size: SIMD3<Int>? = nil) throws -> NBT {
        let nodes = try ticks.compounds(name)
        guard !nodes.isEmpty else { return ticks }
        return .list(
            type: 10,
            try nodes.compactMap { node -> NBT? in
                guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid Litematic tick") }
                if let size {
                    for (axis, key) in ["x", "y", "z"].enumerated() {
                        guard let number = fields[key]?.integer else { throw WorldError.invalid("Cannot trim a Litematic tick without complete coordinates") }
                        let point = number.addingReportingOverflow(delta[axis])
                        if point.overflow || point.partialValue < 0 || point.partialValue >= size[axis] { return nil }
                    }
                }
                for (axis, key) in ["x", "y", "z"].enumerated() where delta[axis] != 0 {
                    guard let original = fields[key] else { continue }
                    guard let number = original.integer else { throw WorldError.invalid("Invalid Litematic tick coordinate") }
                    let translated = number.addingReportingOverflow(delta[axis])
                    guard !translated.overflow, let coordinate = Int32(exactly: translated.partialValue) else {
                        throw WorldError.invalid("Litematic tick coordinate is out of range")
                    }
                    switch original {
                    case .byte:
                        guard let value = Int8(exactly: coordinate) else { throw WorldError.invalid("Litematic tick coordinate exceeds its NBT type") }
                        fields[key] = .byte(value)
                    case .short:
                        guard let value = Int16(exactly: coordinate) else { throw WorldError.invalid("Litematic tick coordinate exceeds its NBT type") }
                        fields[key] = .short(value)
                    case .int: fields[key] = .int(coordinate)
                    case .long: fields[key] = .long(Int64(coordinate))
                    case .float:
                        let value = Float(coordinate)
                        guard Double(value) == Double(coordinate) else { throw WorldError.invalid("Litematic tick coordinate exceeds its NBT type") }
                        fields[key] = .float(value)
                    case .double: fields[key] = .double(Double(coordinate))
                    default: throw WorldError.invalid("Invalid Litematic tick coordinate")
                    }
                }
                return .compound(fields)
            })
    }

    private static func metadata(_ input: NBTCompound) throws -> NBT {
        var root = input
        if case .compound(var metadata)? = root["Metadata"] {
            let all = try self.regions(.compound(root))
            let minimum = minimum(all)
            let maximum = all.reduce(minimum) { a, r in
                let p = r.minimum &+ r.size
                return SIMD3(max(a.x, p.x), max(a.y, p.y), max(a.z, p.z))
            }
            metadata["RegionCount"] = .int(Int32(all.count))
            metadata["EnclosingSize"] = position(maximum &- minimum)
            metadata["TotalVolume"] = .long(Int64(all.reduce(0) { $0 + $1.size.x * $1.size.y * $1.size.z }))
            var blocks: Int64 = 0
            for region in all {
                guard let paletteNode = region.root["BlockStatePalette"] else { throw WorldError.invalid("Missing Litematic palette") }
                let palette = try paletteNode.compounds("BlockStatePalette").map(StructureFormat.state)
                guard !palette.isEmpty, case .longs(let words)? = region.root["BlockStates"] else { throw WorldError.invalid("Invalid Litematic palette") }
                let bits = max(2, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
                let volume = try StructureFormat.volume(region.size)
                guard words.count == (volume * bits + 63) / 64 else { throw WorldError.invalid("Invalid Litematic packed length") }
                for i in 0..<volume {
                    let id = paletteIndex(at: i, words: words, bits: bits)
                    guard palette.indices.contains(id) else { throw WorldError.invalid("Invalid Litematic palette index") }
                    if !palette[id].isAir { blocks += 1 }
                }
            }
            metadata["TotalBlocks"] = .long(blocks)
            metadata["TimeModified"] = .long(Int64(Date().timeIntervalSince1970 * 1000))
            root["Metadata"] = .compound(metadata)
        }
        return .compound(root)
    }

    private static func paletteIndex(at index: Int, words: [UInt64], bits: Int) -> Int {
        let bit = index * bits
        let word = bit / 64
        let shift = bit % 64
        var value = words[word] >> shift
        if shift + bits > 64 { value |= words[word + 1] << (64 - shift) }
        return Int(value & ((1 << bits) - 1))
    }

    private static func regionRoot(_ value: BlockClipboard, preserving original: NBT? = nil) throws -> NBT {
        guard !value.indices.contains(BlockClipboard.omitted) else {
            throw WorldError.invalid("Litematic cannot preserve omitted cells exactly; export sparse selections as NBT")
        }
        var palette = [BlockState.air]
        var lookup: [BlockState: Int] = [BlockState.air: 0]
        let remap = value.palette.map { state -> Int in
            if let id = lookup[state] { return id }
            let id = palette.count
            lookup[state] = id
            palette.append(state)
            return id
        }
        let bits = max(2, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
        var words = [UInt64](repeating: 0, count: (value.indices.count * bits + 63) / 64)
        for (i, id) in value.indices.enumerated() {
            let n = UInt64(remap[Int(id)])
            let bit = i * bits
            let word = bit / 64
            let shift = bit % 64
            words[word] |= n << shift
            if shift + bits > 64 { words[word + 1] |= n >> (64 - shift) }
        }
        let entries = try JavaPaletteWrite.preservingEntries(palette.map(\.nbt), original: original?["BlockStatePalette"]?.items ?? [])
        return .compound([
            "Position": position(.zero), "Size": position(value.size), "BlockStatePalette": .list(type: 10, entries),
            "BlockStates": .longs(words), "TileEntities": .list(type: 10, value.objects.map(\.data)), "Entities": .list(type: 10, value.entities ?? []),
        ])
    }

    private static func minimum(_ regions: [Region]) -> SIMD3<Int> {
        regions.dropFirst().reduce(regions[0].minimum) { a, r in SIMD3(min(a.x, r.minimum.x), min(a.y, r.minimum.y), min(a.z, r.minimum.z)) }
    }
    private static func vector(_ node: NBT?) throws -> SIMD3<Int> {
        guard let x = node?["x"]?.integer, let y = node?["y"]?.integer, let z = node?["z"]?.integer,
            [x, y, z].allSatisfy({ WorldLimits.horizontal.contains($0) })
        else { throw WorldError.invalid("Invalid Litematic vector") }
        return SIMD3(x, y, z)
    }
    private static func position(_ p: SIMD3<Int>) -> NBT { .compound(["x": .int(Int32(p.x)), "y": .int(Int32(p.y)), "z": .int(Int32(p.z))]) }
}
