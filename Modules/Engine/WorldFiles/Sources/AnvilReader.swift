import FileIO
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package struct AnvilReader: Sendable {
    package let world: URL
    package var regions: URL { world.appendingPathComponent("region") }

    package func location() throws -> WorldLocation { try WorldStart(world: world).location }

    package static func regionFileName(_ address: ColumnAddress) -> String {
        "r.\(floorDiv(address.x,32)).\(floorDiv(address.z,32)).mca"
    }

    package func read(_ address: ColumnAddress) throws -> ChunkColumn? {
        try source(address).map { try Self.decode($0, address: address) }
    }

    package func source(_ address: ColumnAddress, folder: String = "region") throws -> ChunkSource? {
        let regions = world.appendingPathComponent(folder)
        return try Self.withChunkRecord(address, in: regions) { file, size, encoding in
            let external = encoding & 128 != 0
            let compressed =
                try external
                ? BoundedFile.read(
                    regions.appendingPathComponent("c.\(address.x).\(address.z).mcc"), limit: 64 << 20, reason: "External chunk exceeds read limit")
                : Self.exact(file, size - 1)
            let compression = encoding & 127
            guard (1...4).contains(compression) else { throw WorldError.invalid("Chunk compression \(compression) is not supported yet") }
            return ChunkSource(compression: compression, payload: compressed, external: external)
        }
    }

    static func referencesExternalChunk(_ address: ColumnAddress, in regions: URL) throws -> Bool {
        try withChunkRecord(address, in: regions) { _, _, encoding in encoding & 128 != 0 } ?? false
    }

    private static func withChunkRecord<Value>(
        _ address: ColumnAddress, in regions: URL, read: (FileHandle, Int, UInt8) throws -> Value
    ) throws -> Value? {
        let rx = floorDiv(address.x, 32)
        let rz = floorDiv(address.z, 32)
        let path = regions.appendingPathComponent(Self.regionFileName(address))
        let input: (handle: FileHandle, size: Int64, modified: TimeInterval)
        do { input = try FileInput.open(path) } catch CocoaError.fileReadNoSuchFile { return nil }
        let file = input.handle
        defer { try? file.close() }
        let fileSize = input.size
        if fileSize == 0 { return nil }
        guard fileSize >= 8192 else { throw WorldError.invalid("Truncated region: \(path.lastPathComponent)") }
        let index = (address.x - rx * 32) + 32 * (address.z - rz * 32)
        try file.seek(toOffset: UInt64(index * 4))
        let stamp = try exact(file, 4)
        var header = BinaryInput(stamp)
        let location = try header.u32()
        if location == 0 { return nil }
        let sector = Int(location >> 8)
        let count = Int(location & 255)
        guard sector >= 2, count > 0, Int64(sector * 4096 + 5) <= fileSize else { throw WorldError.invalid("Invalid region sector") }
        try file.seek(toOffset: UInt64(sector * 4096))
        var length = BinaryInput(try exact(file, 5))
        let size = Int(try length.u32())
        let encoding = try length.u8()
        guard size >= 1, size <= count * 4096 - 4, Int64(sector * 4096 + 4 + size) <= fileSize else { throw WorldError.invalid("Invalid chunk length") }
        guard encoding & 128 == 0 || size == 1 else { throw WorldError.invalid("Invalid external chunk reference") }
        let result = try read(file, size, encoding)
        try file.seek(toOffset: UInt64(index * 4))
        guard try exact(file, 4) == stamp else { throw WorldError.invalid("World changed while reading; reopen this world") }
        return result
    }

    package static func payload(_ source: ChunkSource) throws -> Data {
        let data: Data
        switch source.compression {
        case 1: data = try Inflater.decode(source.payload, windowBits: 31)
        case 2: data = try Inflater.decode(source.payload, windowBits: 15)
        case 3: data = source.payload
        case 4: data = try LZ4Chunk.decode(source.payload)
        default: throw WorldError.invalid("Unsupported chunk compression")
        }
        return data
    }

    package static func entities(_ source: ChunkSource, address: ColumnAddress) throws -> [WorldEntity] {
        try entityRecords(source, address: address).values
    }

    package static func entityRecords(_ source: ChunkSource, address: ColumnAddress) throws -> EntityChunkRecords {
        let data = try payload(source)
        var reader = NBTReader(data)
        let root = try reader.read()
        let version: Int?
        if case .int(let value)? = root["DataVersion"] { version = Int(value) } else { version = nil }
        guard case .ints(let position)? = root["Position"], position.count == 2,
            Int(position[0]) == address.x, Int(position[1]) == address.z
        else {
            return EntityChunkRecords(
                values: [],
                quarantined: [
                    QuarantinedRecord(
                        column: address, folder: "entities", path: [], index: nil,
                        payload: data, reason: "Entity chunk address does not match its region entry; its original container is quarantined", position: nil,
                        dataVersion: version)
                ], version: EntityVersion(version))
        }
        return try WorldRecordRead.entities(root["Entities"], address: address, folder: "entities", path: ["Entities"], dataVersion: version, data: { data })
    }

    package static func decode(_ source: ChunkSource, address: ColumnAddress) throws -> ChunkColumn {
        try decodedTerrain(source, address: address).column
    }

    static func decodedTerrain(_ source: ChunkSource, address: ColumnAddress) throws -> (column: ChunkColumn, root: NBT, payload: Data) {
        let data = try payload(source)
        var nbt = NBTReader(data)
        let root = try nbt.read()
        let column = try Self.column(root, address: address, sourceBytes: source.payload.count, fingerprint: Inflater.checksum(data), raw: data)
        return (column, root, data)
    }

    package static func column(_ root: NBT, address: ColumnAddress, sourceBytes: Int, fingerprint: UInt32, raw: Data? = nil) throws -> ChunkColumn {
        guard case .int(let version)? = root["DataVersion"], version >= 1451 else { throw WorldError.invalid("This viewer requires Java 1.13 or later") }
        let body = root["Level"] ?? root
        guard case .compound = body else { throw WorldError.invalid("Chunk must be a compound") }
        if let status = body["Status"] {
            guard let value = status.text else { throw WorldError.invalid("Invalid chunk generation status") }
            guard JavaChunkStatus.canRead(value, dataVersion: Int(version)) else { throw WorldError.notGenerated }
        }
        guard case .int(let x)? = body["xPos"], case .int(let z)? = body["zPos"],
            Int(x) == address.x, Int(z) == address.z
        else { throw WorldError.invalid("Chunk address does not match its region entry") }
        guard let sections = body["sections"] ?? body["Sections"] else { throw WorldError.invalid("Chunk has no section list") }
        guard case .list(let sectionType, let sectionValues) = sections, sectionType == 10 || sectionType == 0 && sectionValues.isEmpty else {
            throw WorldError.invalid("Invalid section list type")
        }
        var pages: [Int: SectionPage] = [:]
        var biomes: [Int: BiomePage] = [:]
        var seen = Set<Int>()
        var lights: [Int: SavedLightSection] = [:]
        var lightIssues: [String] = []
        let lightFlag = version < 1911 ? "LightPopulated" : "isLightOn"
        let lightValid = (body[lightFlag]?.javaByte ?? 0) != 0
        for section in try sections.compounds("sections") {
            guard let yValue = section["Y"]?.number, yValue >= -128, yValue < 128, yValue.rounded() == yValue else {
                throw WorldError.invalid("Invalid section Y coordinate")
            }
            let y = Int(yValue)
            guard seen.insert(y).inserted else { throw WorldError.invalid("Duplicate section Y") }
            if lightValid {
                func light(_ name: String) -> Data? {
                    guard let value = section[name] else { return nil }
                    guard case .bytes(let bytes) = value, bytes.count == 2048 else {
                        lightIssues.append("Invalid saved \(name) in section \(y); light is unavailable")
                        return nil
                    }
                    return bytes
                }
                let issueCount = lightIssues.count
                let sky = light("SkyLight")
                let block = light("BlockLight")
                if lightIssues.count == issueCount {
                    lights[y] = SavedLightSection(sky: sky, block: block)
                }
            }
            if let data = section["biomes"] { biomes[y] = try BiomePage.read(data) }
            let modern = section["block_states"]
            let states = modern ?? section
            guard case .compound = states else { throw WorldError.invalid("Block states must be a compound") }
            let payload = states["data"] ?? states["BlockStates"]
            guard let entries = states["palette"] ?? states["Palette"] else {
                guard modern == nil, payload == nil else { throw WorldError.invalid("Block states have no palette") }
                continue
            }
            let palette = try entries.compounds("block palette").map { entry -> BlockState in
                guard let name = entry["Name"]?.text, !name.isEmpty else { throw WorldError.invalid("Block state has no name") }
                var properties: [String: String] = [:]
                if let value = entry["Properties"] {
                    guard case .compound(let fields) = value else { throw WorldError.invalid("Block properties must be a compound") }
                    for (key, field) in fields {
                        guard let text = field.text, properties.updateValue(text, forKey: key) == nil else {
                            throw WorldError.invalid("Invalid or ambiguous block property")
                        }
                    }
                }
                return BlockState(name: name, properties: properties)
            }
            guard !palette.isEmpty, palette.count <= 4096 else { throw WorldError.invalid("Invalid block palette size") }
            let words: [UInt64]?
            if let payload {
                guard case .longs(let values) = payload else { throw WorldError.invalid("Packed block states must be a long array") }
                words = values
            } else {
                words = nil
            }
            let bits = max(4, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
            let indices = try unpack(words, bits: bits, paletteCount: palette.count, dense: version < 2529)
            pages[y] = SectionPage(y: y, palette: palette, indices: indices)
        }
        let prefix = root["Level"] == nil ? [String]() : ["Level"]
        let data = { try raw ?? NBTWriter.encode(root) }
        let entities = try WorldRecordRead.entities(
            body["Entities"], address: address, folder: "region", path: prefix + ["Entities"], dataVersion: Int(version), data: data)
        let name = body["block_entities"] == nil ? "TileEntities" : "block_entities"
        let objects = try WorldRecordRead.blockEntities(body[name], address: address, path: prefix + [name], data: data)
        let records = (entities.quarantined ?? []) + objects.records
        if lightValid, !lights.isEmpty, lightIssues.isEmpty {
            for (y, page) in pages where lights[y] == nil && page.palette.contains(where: { !$0.isAir }) {
                lights[y] = SavedLightSection(sky: nil, block: nil)
            }
        }
        lights = lights.filter { y, light in
            light.sky != nil || light.block != nil || pages[y]?.palette.contains(where: { !$0.isAir }) == true
        }
        var heightmap: [Int]?
        var heightmapIssue: String?
        do {
            heightmap = try readHeightmap(body, version: Int(version))
        } catch {
            heightmapIssue = "Chunk \(address.x), \(address.z): " + error.localizedDescription
        }
        return ChunkColumn(
            address: address, dataVersion: Int(version), sections: pages, sourceBytes: sourceBytes, fingerprint: fingerprint,
            entities: entities.values, blockEntities: objects.values, biomes: biomes.isEmpty ? nil : biomes, generationStatus: body["Status"]?.text,
            quarantined: records.isEmpty ? nil : records, light: lights.isEmpty && (!lightValid || !lightIssues.isEmpty) ? nil : lights,
            lightIssues: lightIssues.isEmpty ? nil : lightIssues, motionBlocking: heightmap, motionBlockingIssue: heightmapIssue,
            minimumY: try? readMinimumY(body, version: Int(version)))
    }

    private static func readMinimumY(_ body: NBT, version: Int) throws -> Int? {
        if let position = body["yPos"] {
            guard let section = position.integer, Int8(exactly: section) != nil else {
                throw WorldError.invalid("Invalid yPos in saved MOTION_BLOCKING heightmap; heights are unavailable")
            }
            return section * 16
        }
        return version < 2825 ? 0 : nil
    }

    private static func readHeightmap(_ body: NBT, version: Int) throws -> [Int]? {
        guard case .longs(let words)? = body["Heightmaps"]?["MOTION_BLOCKING"] else { return nil }
        let bits = words.count == 37 || words.count == 36 ? 9 : 0
        guard bits > 0 else { return nil }
        let dense = version < 2529
        let perWord = 64 / bits
        guard words.count == (dense ? (256 * bits + 63) / 64 : (256 + perWord - 1) / perWord) else { return nil }
        guard let minimum = try readMinimumY(body, version: version) else { return nil }
        return try (0..<256).map { index in
            let word = dense ? index * bits / 64 : index / perWord
            let shift = dense ? index * bits % 64 : index % perWord * bits
            var value = words[word] >> shift
            if dense && shift + bits > 64 { value |= words[word + 1] << (64 - shift) }
            let height = minimum + Int(value & 511)
            guard height <= CoordinateLimits.height.upperBound else {
                throw WorldError.invalid("Saved MOTION_BLOCKING heightmap exceeds the supported world height; heights are unavailable")
            }
            return height
        }
    }

    package static func unpack(_ words: [UInt64]?, bits: Int, paletteCount: Int, dense: Bool) throws -> [UInt16] {
        guard (4...12).contains(bits), (1...4096).contains(paletteCount), paletteCount <= 1 << bits else {
            throw WorldError.invalid("Invalid packed block layout")
        }
        guard let words else {
            guard paletteCount == 1 else { throw WorldError.invalid("Missing packed block states") }
            return [UInt16](repeating: 0, count: 4096)
        }
        let perWord = 64 / bits
        let mask = (UInt64(1) << bits) - 1
        let expected = dense ? (4096 * bits + 63) / 64 : (4096 + perWord - 1) / perWord
        guard words.count == expected else { throw WorldError.invalid("Incorrect packed block array length") }
        var result = [UInt16](repeating: 0, count: 4096)
        for i in result.indices {
            let word = dense ? i * bits / 64 : i / perWord
            let shift = dense ? i * bits % 64 : i % perWord * bits
            var value = words[word] >> shift
            if dense && shift + bits > 64 { value |= words[word + 1] << (64 - shift) }
            value &= mask
            guard value < paletteCount else { throw WorldError.invalid("Block palette index out of range") }
            result[i] = UInt16(value)
        }
        return result
    }

    private static func exact(_ file: FileHandle, _ count: Int) throws -> Data {
        let data = try file.read(upToCount: count) ?? Data()
        guard data.count == count else { throw WorldError.invalid("Truncated chunk payload") }
        return data
    }
    package init(world: URL) {
        self.world = world
    }
}
