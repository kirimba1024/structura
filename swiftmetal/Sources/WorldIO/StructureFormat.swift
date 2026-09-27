import Foundation

enum StructureFormat {
    static func read(_ file: URL) throws -> BlockClipboard {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
        let input = try Data(contentsOf: file), compressed = input.starts(with: [0x1f,0x8b])
        var reader = NBTReader(compressed ? try Inflater.decode(input) : input)
        let root = try reader.read(), schematic = root["Schematic"] ?? root
        if schematic["Version"] != nil { return try sponge(schematic) }
        let dimensions = root["size"]?.items.compactMap(\.integer) ?? []
        guard dimensions.count == 3 else { throw WorldError.invalid("Unsupported structure format") }
        let size3 = SIMD3(dimensions[0],dimensions[1],dimensions[2]), count = try volume(size3)
        let entries = root["palette"]?.items ?? []
        let palette = try entries.map(state)
        guard !palette.isEmpty,root["entities"]?.items.isEmpty != false else { throw WorldError.invalid("Structures containing creatures are not supported by the block clipboard") }
        var indices = [UInt32](repeating: BlockClipboard.omitted,count: count), objects: [BlockEntity] = [], seen = Set<Int>()
        for block in root["blocks"]?.items ?? [] {
            let xyz = block["pos"]?.items.compactMap(\.integer) ?? []
            guard xyz.count == 3,let id = block["state"]?.integer,palette.indices.contains(id) else { throw WorldError.invalid("Invalid structure block") }
            let p = BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2]), index = try offset(p,size: size3)
            guard seen.insert(index).inserted else { throw WorldError.invalid("Duplicate structure block") }
            indices[index] = UInt32(id)
            if let nbt = block["nbt"] { objects.append(BlockEntity(position: p,data: nbt).moved(to: p)) }
        }
        let result = BlockClipboard(size: size3,palette: palette,indices: indices,objects: objects)
        try result.validate(); return result
    }

    static func write(_ clipboard: BlockClipboard,to file: URL) throws {
        try clipboard.validate()
        let root: NBT
        guard clipboard.size.x <= 65535,clipboard.size.z <= 65535 else { throw WorldError.invalid("Structure dimensions exceed the format limit") }
        if file.pathExtension.lowercased() == "schem" {
            guard !clipboard.indices.contains(BlockClipboard.omitted) else { throw WorldError.invalid("This sparse structure contains omitted blocks; export it as .nbt to preserve them") }
            let palette = Dictionary(uniqueKeysWithValues: clipboard.palette.enumerated().map { ($0.element.identifier,NBT.int(Int32($0.offset))) })
            var bytes = Data()
            for index in clipboard.indices {
                var value = index
                repeat { let byte = UInt8(value & 127); value >>= 7; bytes.append(value == 0 ? byte : byte | 128) } while value > 0
            }
            let objects: [NBT] = clipboard.objects.map { object in
                let p = object.position
                return .compound(["Id":object.data["id"] ?? .string(""),"Pos":.ints([Int32(p.x),Int32(p.y),Int32(p.z)]),"Data":object.data])
            }
            root = .compound(["Schematic":.compound(["Version":.int(3),"DataVersion":.int(3955),
                "Width":.short(Int16(bitPattern: UInt16(clipboard.size.x))),"Height":.short(Int16(clipboard.size.y)),"Length":.short(Int16(bitPattern: UInt16(clipboard.size.z))),
                "Offset":.ints([0,0,0]),"Blocks":.compound(["Palette":.compound(palette),"Data":.bytes(bytes),"BlockEntities":.list(type: 10,objects)])])])
        } else {
            let objects = Dictionary(uniqueKeysWithValues: clipboard.objects.map { ($0.position,$0.data) })
            let blocks: [NBT] = clipboard.indices.enumerated().compactMap { i,state in
                guard state != BlockClipboard.omitted else { return nil }
                let p = BlockPosition(x: i%clipboard.size.x,y: i/(clipboard.size.x*clipboard.size.z),z: i/clipboard.size.x%clipboard.size.z)
                var fields: [String: NBT] = ["pos":.list(type: 3,[.int(Int32(p.x)),.int(Int32(p.y)),.int(Int32(p.z))]),"state":.int(Int32(state))]
                fields["nbt"] = objects[p]
                return .compound(fields)
            }
            root = .compound(["DataVersion":.int(3955),"size":.list(type: 3,[.int(Int32(clipboard.size.x)),.int(Int32(clipboard.size.y)),.int(Int32(clipboard.size.z))]),
                "palette":.list(type: 10,clipboard.palette.map(\.nbt)),"blocks":.list(type: 10,blocks),"entities":.list(type: 10,[])])
        }
        try Deflater.encode(NBTWriter.encode(root),gzip: true).write(to: file,options: .atomic)
    }

    private static func sponge(_ root: NBT) throws -> BlockClipboard {
        guard let version = root["Version"]?.integer,[2,3].contains(version),let x = root["Width"]?.integer,
              let y = root["Height"]?.integer,let z = root["Length"]?.integer else { throw WorldError.invalid("Unsupported Sponge schematic version") }
        let size = SIMD3(x & 65535,y & 65535,z & 65535), count = try volume(size), blocks = version == 3 ? root["Blocks"] ?? root : root
        guard case .compound(let entries)? = blocks["Palette"],case .bytes(let bytes)? = blocks[version == 3 ? "Data" : "BlockData"],
              !entries.isEmpty,entries.count <= 65536,root["Entities"]?.items.isEmpty != false else { throw WorldError.invalid("Invalid schematic palette or unsupported creatures") }
        var palette: [BlockState] = [], ids: [UInt32: UInt32] = [:]
        for (name,value) in entries.sorted(by: { ($0.value.integer ?? -1) < ($1.value.integer ?? -1) }) {
            guard let id = value.integer,id >= 0,id <= Int(UInt32.max),ids[UInt32(id)] == nil else { throw WorldError.invalid("Invalid schematic palette index") }
            ids[UInt32(id)] = UInt32(palette.count); palette.append(try BlockState(identifier: name))
        }
        var indices: [UInt32] = [], cursor = 0
        indices.reserveCapacity(count)
        for _ in 0..<count {
            var value: UInt32 = 0, done = false
            for shift in stride(from: 0,through: 28,by: 7) {
                guard cursor < bytes.count else { throw WorldError.invalid("Truncated schematic blocks") }
                let byte = bytes[cursor]; cursor += 1
                guard shift < 28 || byte < 16 else { throw WorldError.invalid("Invalid schematic block index") }
                value |= UInt32(byte & 127) << shift
                if byte < 128 { done = true; break }
            }
            guard done,let id = ids[value] else { throw WorldError.invalid("Invalid schematic block index") }
            indices.append(id)
        }
        guard cursor == bytes.count else { throw WorldError.invalid("Trailing schematic block bytes") }
        var objects: [BlockEntity] = []
        for object in blocks["BlockEntities"]?.items ?? [] {
            guard case .ints(let pos)? = object["Pos"],pos.count == 3,case .compound(var data) = version == 3 ? object["Data"] ?? .compound([:]) : object else { throw WorldError.invalid("Invalid schematic block entity") }
            let p = BlockPosition(x: Int(pos[0]),y: Int(pos[1]),z: Int(pos[2])); _ = try offset(p,size: size)
            data["id"] = object["Id"]; if version == 2 { data["Id"] = nil; data["Pos"] = nil }
            objects.append(BlockEntity(position: p,data: .compound(data)).moved(to: p))
        }
        let result = BlockClipboard(size: size,palette: palette,indices: indices,objects: objects)
        try result.validate(); return result
    }

    private static func state(_ value: NBT) throws -> BlockState {
        guard let name = value["Name"]?.text else { throw WorldError.invalid("Missing block state name") }
        var properties: [String: String] = [:]
        if let data = value["Properties"] {
            guard case .compound(let fields) = data else { throw WorldError.invalid("Invalid block properties") }
            for (name,value) in fields { guard let text = value.text else { throw WorldError.invalid("Invalid block property") }; properties[name] = text }
        }
        return BlockState(name: name,properties: properties)
    }
    private static func volume(_ size: SIMD3<Int>) throws -> Int {
        guard size.x > 0,size.y > 0,size.z > 0,size.y <= 384,size.x <= 4_194_304,size.z <= 4_194_304,size.x <= 4_194_304/size.z/size.y else { throw WorldError.invalid("Structure exceeds the clipboard limit") }
        return size.x*size.y*size.z
    }
    private static func offset(_ p: BlockPosition,size: SIMD3<Int>) throws -> Int {
        guard p.x >= 0,p.y >= 0,p.z >= 0,p.x < size.x,p.y < size.y,p.z < size.z else { throw WorldError.invalid("Structure coordinate is out of bounds") }
        return p.x+p.z*size.x+p.y*size.x*size.z
    }
}

extension BlockState {
    var identifier: String { properties.isEmpty ? name : name+"["+properties.keys.sorted().map { "\($0)=\(properties[$0]!)" }.joined(separator: ",")+"]" }
    init(identifier: String) throws {
        let parts = identifier.split(separator: "[",maxSplits: 1,omittingEmptySubsequences: false)
        guard !parts[0].isEmpty else { throw WorldError.invalid("Empty block name") }
        var properties: [String: String] = [:]
        if parts.count == 2 {
            guard parts[1].last == "]" else { throw WorldError.invalid("Invalid block properties") }
            for pair in parts[1].dropLast().split(separator: ",") {
                let kv = pair.split(separator: "=",maxSplits: 1)
                guard kv.count == 2,properties[String(kv[0])] == nil else { throw WorldError.invalid("Invalid block properties") }
                properties[String(kv[0])] = String(kv[1])
            }
        }
        let name = String(parts[0])
        guard name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [95,58,47,46,45].contains($0) }),
              name.filter({ $0 == ":" }).count <= 1,!name.hasSuffix(":"),!name.hasPrefix(":") else { throw WorldError.invalid("Invalid block identifier") }
        self.init(name: name.contains(":") ? name : "minecraft:"+name,properties: properties)
    }
}
