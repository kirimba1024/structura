import CryptoKit
import Document
import FileIO
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum AnvilWriter {
    package static func patch(_ root: NBT, column: ChunkColumn, patches: [Int: PagePatch], dimension: String? = nil) throws -> NBT {
        for patch in patches.values { try LegacyBlockContext.validateGameOutput(patch.page.palette) }
        try LegacyBlockContext.validateGameNBT(column.blockEntities.map(\.data))
        guard case .compound(var fields) = root, JavaWriteSupport.worldVersions.contains(column.dataVersion), fields["Level"] == nil else {
            throw WorldError.invalid("World export currently supports Java 1.18–\(MinecraftTarget.name) chunks")
        }
        let original = try AnvilReader.column(root, address: column.address, sourceBytes: 0, fingerprint: 0)
        guard original.isFullyGenerated, column.isFullyGenerated else {
            throw WorldError.invalid("Cannot save edits into a chunk that is still being generated")
        }
        guard patches.allSatisfy({ (-128..<128).contains($0.key) && $0.value.page.y == $0.key }) else {
            throw WorldError.invalid("Invalid section coordinate during export")
        }
        var sections = fields["sections"]?.items ?? []
        var present = Set<Int>()
        var biomes: [Int: NBT] = [:]
        for i in sections.indices {
            guard case .compound(var section) = sections[i], let y = section["Y"]?.integer else { throw WorldError.invalid("Invalid section during export") }
            present.insert(y)
            if let saved = section["biomes"] { biomes[y] = saved }
            if let patch = patches[y] { section["block_states"] = try blockStates(patch.page, preserving: section["block_states"]) }
            section["SkyLight"] = nil
            section["BlockLight"] = nil
            sections[i] = .compound(section)
        }
        for y in patches.keys.sorted() where !present.contains(y) {
            let nearest = biomes.keys.min { abs($0 - y) == abs($1 - y) ? $0 < $1 : abs($0 - y) < abs($1 - y) }
            let saved = try nearest.map { biomes[$0]! } ?? defaultBiomes(dimension)
            sections.append(
                .compound([
                    "Y": .byte(Int8(y)), "block_states": blockStates(patches[y]!.page),
                    "biomes": saved,
                ]))
        }
        fields["sections"] = .list(type: 10, sections)
        let objectKey = fields["block_entities"] == nil && fields["TileEntities"] != nil ? "TileEntities" : "block_entities"
        fields[objectKey] = compoundList(column.blockEntities.map(\.data), preserving: fields[objectKey])
        fields["Heightmaps"] = .compound([:])
        fields["isLightOn"] = .byte(0)
        for name in ["block_ticks", "fluid_ticks"] {
            guard case .list(let kind, let ticks)? = fields[name] else { continue }
            fields[name] = .list(
                type: kind,
                ticks.filter { tick in
                    guard let y = tick["y"]?.integer else { return true }
                    guard let x = tick["x"]?.integer, let z = tick["z"]?.integer else { return true }
                    guard floorDiv(x, 16) == column.address.x, floorDiv(z, 16) == column.address.z else { return true }
                    let sy = floorDiv(y, 16)
                    guard patches[sy] != nil else { return true }
                    let before = original.sections[sy]?.state(x & 15, y & 15, z & 15) ?? BlockState.air
                    let after = column.sections[sy]?.state(x & 15, y & 15, z & 15) ?? BlockState.air
                    guard before != after, let identifier = tick["i"]?.text else { return true }
                    let scheduled = ResourceIdentifier(identifier).identifier
                    if name == "block_ticks" { return scheduled == ResourceIdentifier(after.name).identifier }
                    guard after.name.hasPrefix("minecraft:") else { return true }
                    return scheduled == FluidKind.tickIdentifier(after)
                })
        }
        return .compound(fields)
    }

    static func compoundList(_ values: [NBT], preserving original: NBT?) -> NBT {
        if values.isEmpty, case .list(let tag, _)? = original { return .list(type: tag, []) }
        return .list(type: 10, values)
    }

    package static func blockStates(_ page: SectionPage) -> NBT {
        var fields: [String: NBT] = ["palette": .list(type: 10, page.palette.map(\.nbt))]
        if page.palette.count > 1 {
            let bits = max(4, Int.bitWidth - (page.palette.count - 1).leadingZeroBitCount)
            let perWord = 64 / bits
            var words = [UInt64](repeating: 0, count: (4096 + perWord - 1) / perWord)
            for (i, value) in page.indices.enumerated() { words[i / perWord] |= UInt64(value) << (i % perWord * bits) }
            fields["data"] = .longs(words)
        }
        return .compound(fields)
    }

    private static func blockStates(_ page: SectionPage, preserving original: NBT?) throws -> NBT {
        let fresh = blockStates(page)
        guard case .compound(var fields)? = original else { return fresh }
        let entries = try JavaPaletteWrite.preservingEntries(fresh["palette"]!.items, original: (fields["palette"] ?? fields["Palette"])?.items ?? [])
        fields["palette"] = .list(type: 10, entries)
        fields["data"] = fresh["data"]
        fields["Palette"] = nil
        fields["BlockStates"] = nil
        return .compound(fields)
    }

    package static func write(_ changes: [ColumnAddress: Data], to regions: URL, removing: Set<ColumnAddress> = []) throws {
        let writes = try prepare(changes, to: regions, removing: removing)
        for write in writes { try write.check() }
        for write in writes { try write.install() }
    }

    package static func prepare(
        _ changes: [ColumnAddress: Data], to regions: URL, removing: Set<ColumnAddress> = [], regionOrder: [ColumnAddress] = [], compressionLevel: Int32 = 1
    ) throws -> [FileWrite] {
        var writes: [FileWrite] = []
        let groups = Dictionary(grouping: Set(changes.keys).union(removing)) { ColumnAddress(x: floorDiv($0.x, 32), z: floorDiv($0.z, 32)) }
        let ordered = regionOrder.filter { groups[$0] != nil } + groups.keys.filter { !regionOrder.contains($0) }.sorted()
        for region in ordered {
            let addresses = groups[region]!
            let file = regions.appendingPathComponent("r.\(region.x).\(region.z).mca")
            var data: Data
            let expected: Data?
            do {
                data = try BoundedFile.read(file, limit: 512 << 20, reason: "Invalid region export size")
                expected = Data(SHA256.hash(data: data))
            } catch CocoaError.fileReadNoSuchFile {
                data = Data()
                expected = nil
            }
            if data.isEmpty { data = Data(repeating: 0, count: 8192) }
            guard data.count >= 8192, data.count <= 512 << 20 else { throw WorldError.invalid("Invalid region export size") }
            if data.count % 4096 != 0 { data.append(Data(repeating: 0, count: 4096 - data.count % 4096)) }
            var sectors = try RegionSectors(data)
            var chunkDigests: [ColumnAddress: Data] = [:]
            var cleanup: [FileWrite] = []
            func index(_ address: ColumnAddress) -> Int { (address.x - region.x * 32) + (address.z - region.z * 32) * 32 }
            func scheduleExternalRemoval(_ address: ColumnAddress) throws {
                let external = regions.appendingPathComponent("c.\(address.x).\(address.z).mcc")
                if let digest = try DurableFile.digest(external) {
                    cleanup.append(FileWrite(file: external, data: nil, expected: digest, unreferencedChunk: address))
                }
            }
            var externalCompressions: [ColumnAddress: UInt8] = [:]
            for address in addresses {
                let position = index(address) * 4
                let location = data[position..<position + 4].reduce(0) { $0 << 8 | Int($1) }
                guard location != 0 else { continue }
                let offset = (location >> 8) * 4096
                guard offset + 5 <= data.count else { throw WorldError.invalid("Invalid external chunk reference") }
                let encoding = data[offset + 4]
                if encoding & 128 != 0 { externalCompressions[address] = encoding & 127 }
            }
            for address in addresses { sectors.release(index(address)) }
            for address in addresses.sorted() {
                if removing.contains(address) {
                    try scheduleExternalRemoval(address)
                    let index = index(address)
                    data.replaceSubrange(index * 4..<(index * 4 + 4), with: [UInt8](repeating: 0, count: 4))
                    data.replaceSubrange(4096 + index * 4..<(4100 + index * 4), with: [UInt8](repeating: 0, count: 4))
                    continue
                }
                var compressed = try Deflater.encode(changes[address]!, level: compressionLevel)
                var compression: UInt8 = 2
                let external = compressed.count + 5 > 255 * 4096
                if external, let previous = externalCompressions[address], previous != 2 {
                    compression = previous
                    switch previous {
                    case 1: compressed = try Deflater.encode(changes[address]!, gzip: true, level: compressionLevel)
                    case 3: compressed = changes[address]!
                    case 4: compressed = try LZ4Chunk.encode(changes[address]!)
                    default: throw WorldError.invalid("Cannot safely replace external chunk compression \(previous)")
                    }
                }
                guard !external || compressed.count <= 64 << 20 else { throw WorldError.invalid("External chunk exceeds the read limit") }
                chunkDigests[address] = ChunkSource(compression: compression, payload: compressed).digest
                let payload = external ? Data() : compressed
                let count = external ? 1 : (compressed.count + 5 + 4095) / 4096
                let sector = sectors.allocate(count, for: index(address))
                guard sector <= 0xffffff, sector + count <= (512 << 20) / 4096 else { throw WorldError.invalid("The edited region exceeds its sector limit") }
                if external {
                    let externalFile = regions.appendingPathComponent("c.\(address.x).\(address.z).mcc")
                    writes.append(FileWrite(file: externalFile, data: compressed, expected: try DurableFile.digest(externalFile)))
                } else {
                    try scheduleExternalRemoval(address)
                }
                var record = Data()
                var length = UInt32(payload.count + 1).bigEndian
                withUnsafeBytes(of: &length) { record.append(contentsOf: $0) }
                record.append(compression | (external ? 128 : 0))
                record.append(payload)
                record.append(Data(repeating: 0, count: count * 4096 - record.count))
                if (sector + count) * 4096 > data.count { data.append(Data(repeating: 0, count: (sector + count) * 4096 - data.count)) }
                data.replaceSubrange(sector * 4096..<(sector + count) * 4096, with: record)
                let index = index(address)
                var location = UInt32(sector << 8 | count).bigEndian
                withUnsafeBytes(of: &location) { data.replaceSubrange(index * 4..<(index * 4 + 4), with: $0) }
                var timestamp = UInt32(Date().timeIntervalSince1970).bigEndian
                withUnsafeBytes(of: &timestamp) { data.replaceSubrange(4096 + index * 4..<(4100 + index * 4), with: $0) }
            }
            data.count = sectors.byteCount
            writes.append(FileWrite(file: file, data: data, expected: expected, chunkDigests: chunkDigests, removed: Set(addresses).intersection(removing)))
            writes += cleanup
        }
        return writes
    }
}
