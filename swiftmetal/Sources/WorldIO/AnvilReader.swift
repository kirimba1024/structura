import Foundation

struct AnvilReader: Sendable {
    let world: URL
    var regions: URL { world.appendingPathComponent("region") }

    func location() throws -> WorldLocation {
        let directoryInfo = try WorldDirectory(world)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: regions.path,isDirectory: &directory), directory.boolValue else {
            throw WorldError.invalid("Choose a generated Java dimension with a region folder")
        }
        let file = directoryInfo.root.appendingPathComponent("level.dat")
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        let root = try reader.read()
        guard let data = root["Data"], case .compound = data else { throw WorldError.invalid("level.dat has no Data compound") }
        let player = data["Player"]
        let position = player?["Pos"]?.items.compactMap(\.number) ?? []
        let rotation = player?["Rotation"]?.items.compactMap(\.number) ?? []
        let spawn = SIMD3<Double>(data["SpawnX"]?.number ?? 0, data["SpawnY"]?.number ?? 96, data["SpawnZ"]?.number ?? 0)
        let playerDimension = player?["Dimension"]?.text ?? [0:"minecraft:overworld",-1:"minecraft:the_nether",1:"minecraft:the_end"][player?["Dimension"]?.integer ?? 0]
        let overworld = playerDimension == directoryInfo.dimension.id
        let point = overworld && position.count == 3 ? SIMD3<Double>(position[0], position[1] + 1.62, position[2]) : (directoryInfo.relativePath.isEmpty ? spawn + SIMD3(0,8,0) : SIMD3(0,80,0))
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point.x) < 30_000_001, abs(point.z) < 30_000_001, abs(point.y) < 2048, rotation.allSatisfy(\.isFinite) else {
            throw WorldError.invalid("Invalid player or spawn coordinates")
        }
        return WorldLocation(position: point, yaw: rotation.first ?? 135, pitch: rotation.count == 2 ? min(89,max(-89,rotation[1])) : 20, name: (data["LevelName"]?.text ?? directoryInfo.root.lastPathComponent)+(directoryInfo.relativePath.isEmpty ? "" : " / "+directoryInfo.dimension.name))
    }

    func read(_ address: ColumnAddress) throws -> ChunkColumn? {
        try source(address).map { try Self.decode($0,address: address) }
    }

    func source(_ address: ColumnAddress, folder: String = "region") throws -> ChunkSource? {
        let regions = world.appendingPathComponent(folder)
        let rx = floorDiv(address.x, 32), rz = floorDiv(address.z, 32)
        let path = regions.appendingPathComponent("r.\(rx).\(rz).mca")
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let file = try FileHandle(forReadingFrom: path)
        defer { try? file.close() }
        let fileSize = try file.seekToEnd()
        guard fileSize >= 8192 else { throw WorldError.invalid("Truncated region: \(path.lastPathComponent)") }
        let index = (address.x - rx * 32) + 32 * (address.z - rz * 32)
        try file.seek(toOffset: UInt64(index * 4))
        let stamp = try exact(file, 4)
        var header = BinaryInput(stamp)
        let location = try header.u32()
        if location == 0 { return nil }
        let sector = Int(location >> 8), count = Int(location & 255)
        guard sector >= 2, count > 0, UInt64(sector * 4096 + 5) <= fileSize else { throw WorldError.invalid("Invalid region sector") }
        try file.seek(toOffset: UInt64(sector * 4096))
        var length = BinaryInput(try exact(file, 5))
        let size = Int(try length.u32()), encoding = try length.u8()
        guard size >= 1, size <= count * 4096 - 4, UInt64(sector * 4096 + 4 + size) <= fileSize else { throw WorldError.invalid("Invalid chunk length") }
        let compressed: Data
        if encoding & 128 != 0 {
            guard size == 1 else { throw WorldError.invalid("Invalid external chunk reference") }
            let external = try FileHandle(forReadingFrom: regions.appendingPathComponent("c.\(address.x).\(address.z).mcc"))
            defer { try? external.close() }
            compressed = try external.read(upToCount: (64 << 20) + 1) ?? Data()
            guard compressed.count <= 64 << 20 else { throw WorldError.invalid("External chunk exceeds read limit") }
        } else { compressed = try exact(file, size - 1) }
        try file.seek(toOffset: UInt64(index * 4))
        guard try exact(file, 4) == stamp else { throw WorldError.invalid("World changed while reading; reopen this world") }
        let compression = encoding & 127
        guard (1...4).contains(compression) else { throw WorldError.invalid("Chunk compression \(compression) is not supported yet") }
        return ChunkSource(compression: compression,payload: compressed)
    }

    static func payload(_ source: ChunkSource) throws -> Data {
        let data: Data
        switch source.compression {
        case 1: data = try Inflater.decode(source.payload,windowBits: 31)
        case 2: data = try Inflater.decode(source.payload,windowBits: 15)
        case 3: data = source.payload
        case 4: data = try LZ4Chunk.decode(source.payload)
        default: throw WorldError.invalid("Unsupported chunk compression")
        }
        return data
    }

    static func entities(_ source: ChunkSource,address: ColumnAddress) throws -> [WorldEntity] {
        var reader = NBTReader(try payload(source))
        let root = try reader.read()
        guard case .ints(let position)? = root["Position"], position.count == 2,
              Int(position[0]) == address.x, Int(position[1]) == address.z else {
            throw WorldError.invalid("Entity chunk address does not match its region entry")
        }
        return try WorldEntity.read(root["Entities"])
    }

    static func decode(_ source: ChunkSource,address: ColumnAddress) throws -> ChunkColumn {
        let data = try payload(source)
        var nbt = NBTReader(data)
        return try column(nbt.read(),address: address,sourceBytes: source.payload.count,fingerprint: Inflater.checksum(data))
    }

    static func column(_ root: NBT, address: ColumnAddress, sourceBytes: Int, fingerprint: UInt32) throws -> ChunkColumn {
        guard case .int(let version)? = root["DataVersion"], version >= 1451 else { throw WorldError.invalid("This viewer requires Java 1.13 or later") }
        let body = root["Level"] ?? root
        guard case .compound = body else { throw WorldError.invalid("Chunk must be a compound") }
        if let status = body["Status"] {
            guard let value = status.text, value == "full" || value == "minecraft:full" else { throw WorldError.invalid("Chunk is not fully generated") }
        }
        guard case .int(let x)? = body["xPos"], case .int(let z)? = body["zPos"],
              Int(x) == address.x, Int(z) == address.z else { throw WorldError.invalid("Chunk address does not match its region entry") }
        guard let sections = body["sections"] ?? body["Sections"] else { throw WorldError.invalid("Chunk has no section list") }
        guard case .list(let sectionType,let sectionValues) = sections,sectionType == 10 || sectionType == 0 && sectionValues.isEmpty else { throw WorldError.invalid("Invalid section list type") }
        var pages: [Int: SectionPage] = [:],biomes: [Int: BiomePage] = [:],lights: [Int: LightPage] = [:], seen = Set<Int>()
        for section in try sections.compounds("sections") {
            guard let yValue = section["Y"]?.number, yValue >= -128, yValue < 128, yValue.rounded() == yValue else { throw WorldError.invalid("Invalid section Y coordinate") }
            let y = Int(yValue)
            guard seen.insert(y).inserted else { throw WorldError.invalid("Duplicate section Y") }
            if let data = section["biomes"] { biomes[y] = try BiomePage.read(data) }
            if section["SkyLight"] != nil || section["BlockLight"] != nil {
                let light = try LightPage(section)
                if light.sky != nil || light.block != nil { lights[y] = light }
            }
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
                    properties = try fields.mapValues { field in
                        guard let text = field.text else { throw WorldError.invalid("Invalid block property") }
                        return text
                    }
                }
                return BlockState(name: name, properties: properties)
            }
            guard !palette.isEmpty, palette.count <= 4096 else { throw WorldError.invalid("Invalid block palette size") }
            let words: [UInt64]?
            if let payload {
                guard case .longs(let values) = payload else { throw WorldError.invalid("Packed block states must be a long array") }
                words = values
            } else { words = nil }
            let bits = max(4, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
            let indices = try unpack(words,bits: bits,paletteCount: palette.count,dense: version < 2529)
            pages[y] = SectionPage(y: y,palette: palette,indices: indices)
        }
        return try ChunkColumn(address: address,dataVersion: Int(version),sections: pages,sourceBytes: sourceBytes,fingerprint: fingerprint,
            entities: WorldEntity.read(body["Entities"]),blockEntities: BlockEntity.read(body["block_entities"] ?? body["TileEntities"],address: address),biomes: biomes.isEmpty ? nil : biomes,lights: lights.isEmpty ? nil : lights)
    }

    static func unpack(_ words: [UInt64]?, bits: Int, paletteCount: Int, dense: Bool) throws -> [UInt16] {
        guard (4...12).contains(bits), (1...4096).contains(paletteCount), paletteCount <= 1 << bits else { throw WorldError.invalid("Invalid packed block layout") }
        guard let words else {
            guard paletteCount == 1 else { throw WorldError.invalid("Missing packed block states") }
            return [UInt16](repeating: 0, count: 4096)
        }
        let perWord = 64 / bits, mask = (UInt64(1) << bits) - 1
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

    private func exact(_ file: FileHandle, _ count: Int) throws -> Data {
        let data = try file.read(upToCount: count) ?? Data()
        guard data.count == count else { throw WorldError.invalid("Truncated chunk payload") }; return data
    }
}
