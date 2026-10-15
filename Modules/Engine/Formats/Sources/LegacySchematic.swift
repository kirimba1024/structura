import Minecraft
import WorldModel
import Foundation

package enum LegacySchematic {
    package static func read(_ root: NBT) throws -> BlockClipboard {
        guard root["Materials"]?.text == "Alpha",let x = root["Width"]?.integer,let y = root["Height"]?.integer,let z = root["Length"]?.integer,
              case .bytes(let blocks)? = root["Blocks"],case .bytes(let metadata)? = root["Data"] else { throw WorldError.invalid("Expected an Alpha numeric schematic") }
        let size = SIMD3(x & 65535,y & 65535,z & 65535),count = try StructureFormat.volume(size)
        guard blocks.count == count,metadata.count == count else { throw WorldError.invalid("Legacy schematic arrays have the wrong size") }
        let high: Data
        if case .bytes(let bytes)? = root["AddBlocks"] { high = bytes } else { high = Data() }
        guard high.isEmpty || high.count == (count+1)/2 else { throw WorldError.invalid("Invalid extended block IDs") }
        var palette: [BlockState] = [],lookup: [Int: UInt32] = [:],indices: [UInt32] = []
        indices.reserveCapacity(count)
        for i in 0..<count {
            let upper = high.isEmpty ? 0 : Int(high[i/2] >> (i%2*4) & 15)
            let id = Int(blocks[i]) | upper << 8,data = Int(metadata[i])
            guard data < 16 else { throw WorldError.invalid("Invalid legacy block metadata") }
            let key = id*16+data
            if lookup[key] == nil { lookup[key] = UInt32(palette.count); palette.append(try state(id,data: data)) }
            indices.append(lookup[key]!)
        }
        let objects = try (root["TileEntities"]?.compounds("TileEntities") ?? []).map { node -> BlockEntity in
            let coordinates = ["x","y","z"].compactMap { node[$0]?.integer }
            guard coordinates.count == 3 else { throw WorldError.invalid("Invalid legacy block entity position") }
            let point = BlockPosition(x: coordinates[0],y: coordinates[1],z: coordinates[2])
            guard let i = BlockVolumeIndex.index(point,size: size) else { throw WorldError.invalid("Legacy block entity lies outside its structure") }
            return BlockEntity(position: point,data: try LegacyObjectNBT.block(node,state: palette[Int(indices[i])])).moved(to: point)
        }
        let entities = try (root["Entities"]?.compounds("Entities") ?? []).map(LegacyObjectNBT.entity)
        let value = BlockClipboard(dataVersion: MinecraftTarget.dataVersion,size: size,palette: palette,indices: indices,objects: objects,entities: entities)
        try value.validate(); return value
    }

    private static let translations: Result<[Int: BlockState],Error> = Result {
        guard let file = Bundle.module.url(forResource: "LegacyStates",withExtension: "json") else { throw WorldError.invalid("Legacy state table is missing") }
        let values = try JSONDecoder().decode([String: String].self,from: Data(contentsOf: file))
        return try Dictionary(uniqueKeysWithValues: values.map { key,value in
            guard let id = Int(key) else { throw WorldError.invalid("Invalid legacy state table") }
            return (id,try BlockState(identifier: value))
        })
    }

    private static let reverse: Result<[BlockState: Int],Error> = translations.map { values in
        Dictionary(values.map { ($0.value,$0.key) },uniquingKeysWith: min)
    }

    package static func state(_ id: Int,data: Int) throws -> BlockState {
        guard (0..<4096).contains(id),(0..<16).contains(data),let state = try translations.get()[id*16+data] else { throw WorldError.invalid("No verified legacy translation for numeric block \(id):\(data)") }
        return state
    }

    package static func root(_ value: BlockClipboard) throws -> NBT {
        try value.validate()
        guard value.objects.isEmpty,value.entities?.isEmpty != false else { throw WorldError.invalid("Legacy export cannot preserve modern entity NBT; use NBT or Sponge") }
        guard !value.indices.contains(BlockClipboard.omitted),value.size.x <= 32767,value.size.z <= 32767 else { throw WorldError.invalid("Legacy schematics require a dense selection with dimensions below 32,768") }
        let reverse = try reverse.get()
        let encoded = try value.palette.map { state -> Int in
            let normalized = try BlockCatalog.resolve(state.identifier)
            guard let id = reverse[normalized] else { throw WorldError.invalid("Legacy schematic cannot represent \(state.identifier) exactly") }
            return id
        }
        let ids = value.indices.map { encoded[Int($0)] }
        let blocks = Data(ids.map { UInt8(($0 >> 4) & 255) }),data = Data(ids.map { UInt8($0 & 15) })
        var high = Data(repeating: 0,count: (ids.count+1)/2)
        for (i,id) in ids.enumerated() { high[i/2] |= UInt8(id >> 12) << (i%2*4) }
        var fields: [String: NBT] = ["Materials":.string("Alpha"),"Width":.short(Int16(value.size.x)),"Height":.short(Int16(value.size.y)),"Length":.short(Int16(value.size.z)),
            "Blocks":.bytes(blocks),"Data":.bytes(data),"TileEntities":.list(type: 10,[]),"Entities":.list(type: 10,[])]
        if high.contains(where: { $0 != 0 }) { fields["AddBlocks"] = .bytes(high) }
        return .compound(fields)
    }
}
