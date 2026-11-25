import FileIO
import Foundation
import WorldModel

package enum StructureFormat {
    package static let extensions = StructureFileFormat.allCases.map(\.rawValue)
    package static let decodedLimit = 512 << 20

    package static func read(_ file: URL) throws -> BlockClipboard {
        let bytes = try BoundedFile.read(file, limit: IOLimits.structureBytes, reason: "Structure file exceeds 64 MiB")
        let loaded = try load(bytes, format: StructureFileFormat(fileExtension: file.pathExtension) ?? .nbt)
        return try read(loaded.root, blocks: loaded.blocks)
    }

    package static func validateSelection(_ root: NBT, region: String?, paletteIndex: Int?) throws {
        if let region {
            guard root["format_version"] == nil, root["Materials"] == nil, root["Regions"] != nil else {
                throw WorldError.invalid("Region selection applies only to Litematic structures")
            }
            _ = try LitematicFormat.regions(root, named: region)
        }
        if let paletteIndex {
            let sponge = root["Schematic"] ?? root
            guard root["format_version"] == nil, root["Materials"] == nil, root["Regions"] == nil, sponge["Version"] == nil, root["size"] != nil else {
                throw WorldError.invalid("Palette selection applies only to Java NBT structures")
            }
            let count = root["palettes"]?.items.count ?? 1
            guard paletteIndex >= 0, paletteIndex < count else { throw WorldError.invalid("Alternate palette index is out of range") }
        }
    }

    package static func load(_ data: Data, format: StructureFileFormat) throws -> (root: NBT, blocks: StructureBlocks?) {
        switch format {
        case .snbt, .mcstructure: return (try decode(data, format: format), nil)
        case .nbt, .schem, .litematic, .schematic:
            var reader = NBTReader(data.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(data, limit: decodedLimit) : data)
            return try reader.readStructure()
        }
    }

    package static func fullRoot(_ root: NBT, blocks: StructureBlocks?) -> NBT {
        guard let blocks, case .compound(var fields) = root else { return root }
        fields["blocks"] = .list(type: blocks.count == 0 ? blocks.emptyListType : 10, (0..<blocks.count).map(blocks.record))
        return .compound(fields)
    }

    package static func decode(_ data: Data, format: StructureFileFormat) throws -> NBT {
        if format == .snbt {
            guard let value = String(data: data, encoding: .utf8) else { throw WorldError.invalid("SNBT must use UTF-8") }
            return try SNBT.decode(value)
        }
        var reader = NBTReader(data.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(data) : data, littleEndian: format == .mcstructure)
        return try reader.read()
    }

    package static func encodedRoot(_ root: NBT, format: StructureFileFormat) throws -> Data {
        if format == .schematic { _ = try LegacySchematic.read(root) }
        if format == .mcstructure {
            _ = try BedrockDocument(root)
            return try NBTWriter.encode(root, littleEndian: true)
        }
        return try format == .snbt ? Data(SNBT.encode(root).utf8) : Deflater.encode(NBTWriter.encode(root), gzip: true)
    }

    package static func writeRoot(_ root: NBT, blocks: StructureBlocks? = nil, to file: URL, publication: DurableFile.Publication = .replace) throws {
        let format = StructureFileFormat(fileExtension: file.pathExtension) ?? .nbt
        let bytes: Data
        if format == .nbt, let blocks {
            bytes = try Deflater.encode(NBTWriter.encode(root, blocks: blocks), gzip: true)
        } else {
            bytes = try encodedRoot(fullRoot(root, blocks: blocks), format: format)
        }
        try DurableFile.write(bytes, to: file, publication: publication)
    }

    package static func read(_ root: NBT, blocks: StructureBlocks? = nil, sourceDataVersion: Int? = nil, region: String? = nil, paletteIndex: Int = 0) throws
        -> BlockClipboard
    {
        if root["format_version"] != nil {
            let document = try BedrockDocument(root)
            guard document.positionData.isEmpty, !document.hasUnsupportedSecondary, root["structure"]?["entities"]?.items.isEmpty != false else {
                throw WorldError.invalid(document.warnings.joined(separator: "; ") + ". Use batch convert --allow-loss for an explicit conversion")
            }
            return try document.clipboard().withEntityScope(StructureReferenceScope.read(root))
        }
        if root["Materials"] != nil { return try LegacySchematic.read(root).withEntityScope(StructureReferenceScope.read(root)) }
        if root["Regions"] != nil { return try LitematicFormat.read(root, region: region) }
        let schematic = root["Schematic"] ?? root
        if schematic["Version"] != nil {
            return try sponge(schematic, sourceDataVersion: sourceDataVersion).withEntityScope(StructureReferenceScope.read(root))
        }
        let version = try dataVersion(root, declared: sourceDataVersion)
        let dimensions = root["size"]?.items.compactMap(\.integer) ?? []
        guard dimensions.count == 3 else { throw WorldError.unsupportedStructureFormat }
        let size3 = SIMD3(dimensions[0], dimensions[1], dimensions[2])
        let count = try volume(size3)
        let entries: [NBT]
        if let palettes = root["palettes"]?.items {
            guard palettes.indices.contains(paletteIndex) else { throw WorldError.invalid("Alternate palette index is out of range") }
            entries = palettes[paletteIndex].items
        } else {
            guard paletteIndex == 0 else { throw WorldError.invalid("This structure has only one palette") }
            entries = root["palette"]?.items ?? []
        }
        let palette = try entries.map(state)
        guard !palette.isEmpty else { throw WorldError.invalid("Structure palette is empty") }
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: count)
        var objects: [BlockEntity] = []
        func place(_ p: BlockPosition, state id: Int, nbt: NBT?) throws {
            guard palette.indices.contains(id) else { throw WorldError.invalid("Invalid structure block") }
            let index = try offset(p, size: size3)
            guard indices[index] == BlockClipboard.omitted else { throw WorldError.invalid("Duplicate structure block") }
            indices[index] = UInt32(id)
            if let nbt { objects.append(BlockEntity(position: p, data: BlockEntityType.completing(nbt, for: palette[id])).moved(to: p)) }
        }
        if let blocks {
            for i in 0..<blocks.count { try place(blocks.position(i), state: Int(blocks.states[i]), nbt: blocks.extras[i]?["nbt"]) }
        } else {
            for block in try root["blocks"]?.compounds("blocks") ?? [] {
                let xyz = block["pos"]?.items.compactMap(\.integer) ?? []
                guard xyz.count == 3, let id = block["state"]?.integer else { throw WorldError.invalid("Invalid structure block") }
                try place(BlockPosition(x: xyz[0], y: xyz[1], z: xyz[2]), state: id, nbt: block["nbt"])
            }
        }
        let entities = try (root["entities"]?.compounds("entities") ?? []).map { entry -> NBT in
            guard case .compound(var fields)? = entry["nbt"], let pos = entry["pos"] else { throw WorldError.invalid("Invalid structure entity") }
            fields["Pos"] = pos
            return .compound(fields)
        }
        let result = BlockClipboard(
            dataVersion: version, size: size3, palette: palette, indices: indices, objects: objects, entities: entities.isEmpty ? nil : entities,
            entityScope: try StructureReferenceScope.read(root))
        return try result.compactingPalette()
    }

    package static func write(_ clipboard: BlockClipboard, to file: URL, publication: DurableFile.Publication = .replace) throws {
        try LegacyBlockContext.validateGameOutput(clipboard)
        guard let format = StructureFileFormat(fileExtension: file.pathExtension) else {
            throw WorldError.invalid("Choose NBT, SNBT, Sponge or Litematic output")
        }
        let value: NBT
        switch format {
        case .schematic: value = try LegacySchematic.root(clipboard)
        case .mcstructure: value = try BedrockDocument.root(clipboard)
        case .litematic: value = try LitematicFormat.root(clipboard)
        case .nbt, .snbt, .schem: value = try root(clipboard, spongeVersion: format == .schem ? 3 : nil)
        }
        try writeRoot(StructureReferenceScope.applying(to: value, scope: clipboard.anchorScope), to: file, publication: publication)
    }

    package static func root(_ clipboard: BlockClipboard, spongeVersion: Int?) throws -> NBT {
        try clipboard.validate()
        let root: NBT
        if let spongeVersion {
            guard clipboard.size.x <= 65535, clipboard.size.z <= 65535 else { throw WorldError.invalid("Structure dimensions exceed the format limit") }
            guard !clipboard.indices.contains(BlockClipboard.omitted) else {
                throw WorldError.invalid("This sparse structure contains omitted blocks; export it as .nbt to preserve them")
            }
            var palette: [String: NBT] = [:]
            for (index, state) in clipboard.palette.enumerated() {
                guard palette.updateValue(.int(Int32(index)), forKey: state.identifier) == nil else {
                    throw WorldError.invalid("Duplicate schematic palette identifier: \(state.identifier)")
                }
            }
            var bytes = Data()
            for index in clipboard.indices {
                var value = index
                repeat {
                    let byte = UInt8(value & 127)
                    value >>= 7
                    bytes.append(value == 0 ? byte : byte | 128)
                } while value > 0
            }
            let objects: [NBT] = clipboard.objects.map { object in
                let p = object.position
                return .compound(["Id": object.data["id"] ?? .string(""), "Pos": .ints([Int32(p.x), Int32(p.y), Int32(p.z)]), "Data": object.data])
            }
            var fields: [String: NBT] = [
                "Version": .int(Int32(spongeVersion)), "DataVersion": .int(Int32(clipboard.dataVersion)),
                "Width": .short(Int16(bitPattern: UInt16(clipboard.size.x))), "Height": .short(Int16(clipboard.size.y)),
                "Length": .short(Int16(bitPattern: UInt16(clipboard.size.z))), "Offset": .ints([0, 0, 0]),
            ]
            fields["Entities"] = .list(
                type: 10,
                try (clipboard.entities ?? []).map { node in
                    guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity") }
                    let id = fields.removeValue(forKey: "id")
                    let pos = fields.removeValue(forKey: "Pos")
                    if spongeVersion == 3 { return .compound(["Id": id!, "Pos": pos!, "Data": .compound(fields)]) }
                    fields["Id"] = id
                    fields["Pos"] = pos
                    return .compound(fields)
                })
            if spongeVersion == 1 || spongeVersion == 2 {
                fields["Palette"] = .compound(palette)
                fields["PaletteMax"] = .int(Int32(palette.count))
                fields["BlockData"] = .bytes(bytes)
                fields[spongeVersion == 1 ? "TileEntities" : "BlockEntities"] = .list(
                    type: 10,
                    clipboard.objects.map { object in
                        guard case .compound(var fields) = object.data else { return .compound([:]) }
                        fields["Id"] = fields.removeValue(forKey: "id")
                        for key in ["x", "y", "z"] { fields[key] = nil }
                        fields["Pos"] = .ints([Int32(object.position.x), Int32(object.position.y), Int32(object.position.z)])
                        return .compound(fields)
                    })
                root = .compound(fields)
            } else {
                guard spongeVersion == 3 else { throw WorldError.invalid("Unsupported Sponge export version") }
                fields["Blocks"] = .compound(["Palette": .compound(palette), "Data": .bytes(bytes), "BlockEntities": .list(type: 10, objects)])
                root = .compound(["Schematic": .compound(fields)])
            }
        } else {
            let objects = Dictionary(uniqueKeysWithValues: clipboard.objects.map { ($0.position, $0.data) })
            let blocks: [NBT] = clipboard.indices.enumerated().compactMap { i, state in
                guard state != BlockClipboard.omitted else { return nil }
                let p = BlockPosition(x: i % clipboard.size.x, y: i / (clipboard.size.x * clipboard.size.z), z: i / clipboard.size.x % clipboard.size.z)
                var fields: [String: NBT] = ["pos": .list(type: 3, [.int(Int32(p.x)), .int(Int32(p.y)), .int(Int32(p.z))]), "state": .int(Int32(state))]
                fields["nbt"] = objects[p]
                return .compound(fields)
            }
            root = .compound([
                "DataVersion": .int(Int32(clipboard.dataVersion)),
                "size": .list(type: 3, [.int(Int32(clipboard.size.x)), .int(Int32(clipboard.size.y)), .int(Int32(clipboard.size.z))]),
                "palette": .list(type: 10, clipboard.palette.map(\.nbt)), "blocks": .list(type: 10, blocks),
                "entities": .list(
                    type: 10,
                    try (clipboard.entities ?? []).map { node in
                        let p = try EntityTree.block(node)
                        return .compound([
                            "pos": node["Pos"]!, "blockPos": .list(type: 3, [.int(Int32(p.x)), .int(Int32(p.y)), .int(Int32(p.z))]), "nbt": node,
                        ])
                    }),
            ])
        }
        return StructureReferenceScope.applying(to: root, scope: clipboard.anchorScope)
    }

    private static func sponge(_ root: NBT, sourceDataVersion: Int?) throws -> BlockClipboard {
        guard let version = root["Version"]?.integer, [1, 2, 3].contains(version), let x = root["Width"]?.integer,
            let y = root["Height"]?.integer, let z = root["Length"]?.integer
        else { throw WorldError.invalid("Unsupported Sponge schematic version") }
        let size = SIMD3(x & 65535, y & 65535, z & 65535)
        let count = try volume(size)
        let blocks = version == 3 ? root["Blocks"] ?? root : root
        guard case .compound(let entries)? = blocks["Palette"], case .bytes(let bytes)? = blocks[version == 3 ? "Data" : "BlockData"],
            !entries.isEmpty, entries.count <= 65536
        else { throw WorldError.invalid("Invalid schematic palette") }
        var palette: [BlockState] = []
        var ids: [UInt32: UInt32] = [:]
        for (name, value) in entries.sorted(by: { ($0.value.integer ?? -1) < ($1.value.integer ?? -1) }) {
            guard let id = value.integer, id >= 0, id <= Int(UInt32.max), ids[UInt32(id)] == nil else {
                throw WorldError.invalid("Invalid schematic palette index")
            }
            ids[UInt32(id)] = UInt32(palette.count)
            palette.append(try BlockState(identifier: name))
        }
        var indices: [UInt32] = []
        var cursor = 0
        indices.reserveCapacity(count)
        for _ in 0..<count {
            var value: UInt32 = 0
            var done = false
            for shift in stride(from: 0, through: 28, by: 7) {
                guard cursor < bytes.count else { throw WorldError.invalid("Truncated schematic blocks") }
                let byte = bytes[cursor]
                cursor += 1
                guard shift < 28 || byte < 16 else { throw WorldError.invalid("Invalid schematic block index") }
                value |= UInt32(byte & 127) << shift
                if byte < 128 {
                    done = true
                    break
                }
            }
            guard done, let id = ids[value] else { throw WorldError.invalid("Invalid schematic block index") }
            indices.append(id)
        }
        guard cursor == bytes.count else { throw WorldError.invalid("Trailing schematic block bytes") }
        var objects: [BlockEntity] = []
        let objectsKey = version == 1 ? "TileEntities" : "BlockEntities"
        for object in try blocks[objectsKey]?.compounds(objectsKey) ?? [] {
            guard case .ints(let pos)? = object["Pos"], pos.count == 3, case .compound(var data) = version == 3 ? object["Data"] ?? .compound([:]) : object
            else { throw WorldError.invalid("Invalid schematic block entity") }
            let p = BlockPosition(x: Int(pos[0]), y: Int(pos[1]), z: Int(pos[2]))
            _ = try offset(p, size: size)
            data["id"] = object["Id"]
            if version < 3 {
                data["Id"] = nil
                data["Pos"] = nil
            }
            objects.append(BlockEntity(position: p, data: .compound(data)).moved(to: p))
        }
        let entities = try (root["Entities"]?.compounds("Entities") ?? []).map { node -> NBT in
            guard case .compound(var fields) = version == 3 ? node["Data"] ?? .compound([:]) : node else {
                throw WorldError.invalid("Invalid schematic entity")
            }
            fields["id"] = node["Id"]
            fields["Pos"] = node["Pos"]
            if version < 3 { fields["Id"] = nil }
            return .compound(fields)
        }
        let result = BlockClipboard(
            dataVersion: try dataVersion(root, declared: sourceDataVersion), size: size, palette: palette, indices: indices, objects: objects,
            entities: entities.isEmpty ? nil : entities)
        try result.validate()
        return result
    }

    private static func dataVersion(_ root: NBT, declared: Int? = nil) throws -> Int {
        if let declared, let existing = root["DataVersion"]?.integer, declared != existing {
            throw WorldError.invalid("Declared DataVersion conflicts with the source")
        }
        let version = root["DataVersion"]?.integer ?? declared
        guard let value = version, value > 0, value <= Int32.max else {
            throw WorldError.invalid("Structure DataVersion is missing or invalid; version conversion is not supported")
        }
        return Int(value)
    }

    package static func state(_ value: NBT) throws -> BlockState {
        guard let name = value["Name"]?.text else { throw WorldError.invalid("Missing block state name") }
        var properties: [String: String] = [:]
        if let data = value["Properties"] {
            guard case .compound(let fields) = data else { throw WorldError.invalid("Invalid block properties") }
            for (name, value) in fields {
                guard let text = value.text else { throw WorldError.invalid("Invalid block property") }
                properties[name] = text
            }
        }
        return BlockState(name: name, properties: properties)
    }
    package static func volume(_ size: SIMD3<Int>) throws -> Int {
        guard size.x > 0, size.y > 0, size.z > 0, size.y <= 4096, size.x <= 4_194_304, size.z <= 4_194_304, size.x <= BlockClipboard.cellLimit / size.z / size.y
        else {
            throw WorldError.invalid("Structure exceeds \(BlockClipboard.cellLimit.formatted()) cells")
        }
        return size.x * size.y * size.z
    }
    private static func offset(_ p: BlockPosition, size: SIMD3<Int>) throws -> Int {
        guard p.x >= 0, p.y >= 0, p.z >= 0, p.x < size.x, p.y < size.y, p.z < size.z else { throw WorldError.invalid("Structure coordinate is out of bounds") }
        return p.x + p.z * size.x + p.y * size.x * size.z
    }
}
