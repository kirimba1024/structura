import Foundation

struct BedrockDocument: Sendable {
    let root: NBT
    let size: SIMD3<Int>
    let states: [NBT]
    let layers: [[Int]]
    let positionData: [String: NBT]

    init(_ root: NBT) throws {
        guard root["format_version"] == .int(1) else { throw WorldError.invalid("Bedrock structures require format version 1") }
        let dimensions = root["size"]?.items.compactMap(\.integer) ?? []
        guard dimensions.count == 3 else { throw WorldError.invalid("Invalid Bedrock size") }
        size = SIMD3(dimensions[0],dimensions[1],dimensions[2])
        let count = try StructureFormat.volume(size)
        guard root["structure_world_origin"]?.items.compactMap(\.integer).count == 3,
              let structure = root["structure"],let palette = structure["palette"]?["default"] else { throw WorldError.invalid("Invalid Bedrock structure") }
        states = try palette["block_palette"]?.compounds("block_palette") ?? []
        guard !states.isEmpty,states.count <= 65536 else { throw WorldError.invalid("Invalid Bedrock palette") }
        for state in states {
            guard let name = state["name"]?.text,name.utf8.count <= 256,name.split(separator: ":",omittingEmptySubsequences: false).count == 2,!name.hasPrefix(":"),!name.hasSuffix(":"),
                  name.utf8.allSatisfy({ (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || [95,58,47,46,45].contains($0) }),
                  case .compound(let properties) = state["states"] ?? .compound([:]) else { throw WorldError.invalid("Invalid Bedrock state") }
            guard properties.values.allSatisfy({ [1,3,8].contains($0.tag) }) else { throw WorldError.invalid("Invalid Bedrock property type") }
        }
        guard let values = structure["block_indices"]?.items,values.count == 2 else { throw WorldError.invalid("Bedrock requires two block layers") }
        let paletteCount = states.count
        layers = try values.map { layer in
            let indices = layer.items.compactMap(\.integer)
            guard indices.count == count,layer.items.allSatisfy({ $0.tag == 3 }),indices.allSatisfy({ $0 >= -1 && $0 < paletteCount }) else { throw WorldError.invalid("Invalid Bedrock layer") }
            return indices
        }
        guard case .compound(let records) = palette["block_position_data"] ?? .compound([:]) else { throw WorldError.invalid("Invalid Bedrock position data") }
        for (key,value) in records {
            guard let index = Int(key),String(index) == key,(0..<count).contains(index),case .compound = value else { throw WorldError.invalid("Invalid Bedrock position record") }
        }
        _ = try structure["entities"]?.compounds("entities")
        positionData = records; self.root = root
    }

    var warnings: [String] {
        var result: [String] = []
        if root["structure"]?["entities"]?.items.isEmpty == false { result.append("Bedrock entities are not translated") }
        if !positionData.isEmpty { result.append("Block entity schemas differ between Bedrock and Java; original typed NBT is retained in StructuraBedrockNBT") }
        let knownRoot: Set<String> = ["format_version","size","structure","structure_world_origin"]
        if case .compound(let fields) = root,!Set(fields.keys).subtracting(knownRoot).isEmpty { result.append("Bedrock document metadata is not carried by Java formats") }
        if hasUnsupportedSecondary { result.append("Bedrock secondary blocks are not translated") }
        let used = Set(layers.flatMap { $0 }.filter { $0 >= 0 })
        let table = try? BedrockTranslation.shared.get()
        var stateWarnings = Set<String>()
        for index in used { if let entry = try? table?.entry(states[index]) { stateWarnings.formUnion(entry.warnings) } }
        result += stateWarnings.sorted().map { "Bedrock block states: "+$0 }
        if root["structure_world_origin"]?.items.contains(where: { $0.integer != 0 }) == true { result.append("Bedrock world origin is normalized to zero") }
        if states.contains(where: { entry in
            guard case .compound(let fields) = entry else { return false }
            return !Set(fields.keys).subtracting(["name","states","version"]).isEmpty
        }) { result.append("Additional Bedrock palette fields are not carried by Java formats") }
        for (node,known) in [(root["structure"],["block_indices","entities","palette"]),(root["structure"]?["palette"],["default"]),(root["structure"]?["palette"]?["default"],["block_palette","block_position_data"])] {
            if case .compound(let fields)? = node,!Set(fields.keys).subtracting(known).isEmpty { result.append("Additional Bedrock structure fields are not carried by Java formats") }
        }
        return result
    }

    var hasUnsupportedSecondary: Bool {
        let translated = states.map { try? BedrockStates.java($0,allowLoss: true) }
        return layers[1].enumerated().contains { i,index in
            guard index >= 0 else { return false }
            let secondary = translated[index]
            guard secondary?.name == "minecraft:water",secondary?.properties["level"] == "0" else { return true }
            let primary = layers[0][i]
            guard primary >= 0 else { return false }
            let state = translated[primary]
            return state?.properties["waterlogged"] == nil && state?.isAir != true && state?.name != "minecraft:water"
        }
    }

    func clipboard(allowLoss: Bool = false) throws -> BlockClipboard {
        let used = Set(layers.flatMap { $0 }.filter { $0 >= 0 })
        var translated: [Int: BlockState] = [:]
        for index in used { translated[index] = try BedrockStates.java(states[index],allowLoss: allowLoss) }
        var palette: [BlockState] = [],lookup: [BlockState: UInt32] = [:]
        var indices = [UInt32](repeating: BlockClipboard.omitted,count: layers[0].count)
        for x in 0..<size.x { for y in 0..<size.y { for z in 0..<size.z {
            let i = z+y*size.z+x*size.y*size.z
            guard var state = translated[layers[0][i]] ?? translated[layers[1][i]] else { continue }
            if let water = translated[layers[1][i]],water.name == "minecraft:water",water.properties["level"] == "0" {
                if state.isAir { state = water }
                else if state.properties["waterlogged"] != nil { var properties = state.properties; properties["waterlogged"] = "true"; state = BlockState(name: state.name,properties: properties) }
            }
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices[x+z*size.x+y*size.x*size.z] = lookup[state]!
        } } }
        if palette.isEmpty { palette = [BlockFill.air] }
        var objects: [BlockEntity] = []
        if !positionData.isEmpty {
            guard allowLoss else { throw WorldError.invalid("Bedrock block entities require explicit schema conversion with --allow-loss") }
            for (key,record) in positionData.sorted(by: { Int($0.key)! < Int($1.key)! }) {
                guard let data = record["block_entity_data"],let index = Int(key) else { continue }
                let p = BlockPosition(x: index/(size.y*size.z),y: index/size.z%size.y,z: index%size.z),i = p.x+p.z*size.x+p.y*size.x*size.z
                guard indices[i] != .max else { throw WorldError.invalid("Block entity has no primary block") }
                objects.append(try BedrockObjectNBT.java(data,at: p,state: palette[Int(indices[i])]))
            }
        }
        let value = BlockClipboard(dataVersion: 3955,size: size,palette: palette,indices: indices,objects: objects)
        return try value.compactingPalette()
    }

    static func root(_ value: BlockClipboard,allowLoss: Bool = false) throws -> NBT {
        try value.validate()
        guard allowLoss || (value.objects.isEmpty && value.entities?.isEmpty != false) else { throw WorldError.invalid("Bedrock export cannot translate Java entities or inventories") }
        var states = try value.palette.map { state -> NBT in
            var properties = state.properties
            if properties["waterlogged"] == "true" { properties["waterlogged"] = "false" }
            return try BedrockStates.bedrock(BlockState(name: state.name,properties: properties),allowLoss: allowLoss)
        }
        let wet = value.palette.map { $0.properties["waterlogged"] == "true" }
        let water = Int32(states.count)
        if wet.contains(true) { states.append(try BedrockStates.bedrock(BlockState(name: "minecraft:water",properties: ["level":"0"]))) }
        var secondary: [NBT] = []
        var primary: [NBT] = []; primary.reserveCapacity(value.indices.count)
        for x in 0..<value.size.x { for y in 0..<value.size.y { for z in 0..<value.size.z {
            let index = value.indices[x+z*value.size.x+y*value.size.x*value.size.z]
            primary.append(.int(index == BlockClipboard.omitted ? -1 : Int32(index)))
            secondary.append(.int(index != BlockClipboard.omitted && wet[Int(index)] ? water : -1))
        } } }
        var positions: [String: NBT] = [:]
        for object in value.objects {
            let p = object.position,index = p.z+p.y*value.size.z+p.x*value.size.y*value.size.z
            positions[String(index)] = .compound(["block_entity_data":try BedrockObjectNBT.bedrock(object)])
        }
        return .compound(["format_version":.int(1),"size":.list(type: 3,[.int(Int32(value.size.x)),.int(Int32(value.size.y)),.int(Int32(value.size.z))]),
            "structure_world_origin":.list(type: 3,[.int(0),.int(0),.int(0)]),"structure":.compound([
                "block_indices":.list(type: 9,[.list(type: 3,primary),.list(type: 3,secondary)]),
                "entities":.list(type: 10,[]),"palette":.compound(["default":.compound(["block_palette":.list(type: 10,states),"block_position_data":.compound(positions)])])])])
    }
}

enum BedrockStates {
    static let plain: Set<String> = Set("air stone granite polished_granite diorite polished_diorite andesite polished_andesite cobblestone mossy_cobblestone bedrock dirt coarse_dirt sand red_sand gravel glass tinted_glass obsidian crying_obsidian netherrack end_stone soul_sand soul_soil glowstone sea_lantern iron_block gold_block diamond_block emerald_block coal_block lapis_block redstone_block netherite_block copper_block clay bricks stone_bricks mossy_stone_bricks cracked_stone_bricks chiseled_stone_bricks bookshelf packed_ice blue_ice slime_block honey_block honeycomb_block sponge wet_sponge structure_void barrier".split(separator: " ").map(String.init))
    static let colors = ["white","orange","magenta","light_blue","yellow","lime","pink","gray","light_gray","cyan","purple","blue","brown","green","red","black"]
    static func simple(_ name: String) -> Bool {
        plain.contains(name) || colors.contains(where: { name == $0+"_wool" || name == $0+"_concrete" || name == $0+"_terracotta" || name == $0+"_stained_glass" }) || ["oak","spruce","birch","jungle","acacia","dark_oak","mangrove","cherry","bamboo","crimson","warped"].contains(where: { name == $0+"_planks" })
    }
    static func java(_ value: NBT,allowLoss: Bool = false) throws -> BlockState {
        if let entry = try BedrockTranslation.shared.get().entry(value) {
            guard allowLoss || entry.warnings.isEmpty else { throw WorldError.invalid("Bedrock conversion needs context or changes states: "+entry.warnings.joined(separator: "; ")) }
            return try BlockState(identifier: entry.state)
        }
        guard let name = value["name"]?.text,name.hasPrefix("minecraft:"),case .compound(let states) = value["states"] ?? .compound([:]) else { throw WorldError.invalid("Unsupported Bedrock block") }
        let short = String(name.dropFirst(10))
        if simple(short),states.isEmpty { return BlockState(name: name,properties: [:]) }
        if short == "grass_block",states.isEmpty { return BlockState(name: name,properties: ["snowy":"false"]) }
        if short == "water" || short == "lava",Set(states.keys) == ["liquid_depth"],let level = states["liquid_depth"]?.integer,(0...15).contains(level) {
            return BlockState(name: name,properties: ["level":String(level)])
        }
        if short.hasSuffix("_log") || short.hasSuffix("_wood") || short.hasSuffix("_stem") || short.hasSuffix("_hyphae"),Set(states.keys) == ["pillar_axis"],let axis = states["pillar_axis"]?.text,["x","y","z"].contains(axis) {
            return BlockState(name: name,properties: ["axis":axis])
        }
        throw WorldError.invalid("No verified native Bedrock translation for \(name); native .mcstructure copies remain available")
    }
    static func bedrock(_ value: BlockState,allowLoss: Bool = false) throws -> NBT {
        let short = String(value.name.dropFirst(10)),properties = value.properties
        var states: [String: NBT] = [:]
        if value.name.hasPrefix("minecraft:"),simple(short),properties.isEmpty {} else if short == "grass_block",properties == ["snowy":"false"] {} else if ["water","lava"].contains(short),Set(properties.keys) == ["level"],let n = Int(properties["level"] ?? ""),(0...15).contains(n) {
            states["liquid_depth"] = .int(Int32(n))
        } else if short.hasSuffix("_log") || short.hasSuffix("_wood") || short.hasSuffix("_stem") || short.hasSuffix("_hyphae"),Set(properties.keys) == ["axis"],let axis = properties["axis"],["x","y","z"].contains(axis) {
            states["pillar_axis"] = .string(axis)
        } else {
            let normalized = try BlockCatalog.resolve(value.identifier)
            if let translated = try (allowLoss ? BedrockTranslation.lossyReverse : BedrockTranslation.reverse).get()[normalized] { return translated }
            throw WorldError.invalid("No lossless native Java to Bedrock translation for \(value.identifier)")
        }
        return .compound(["name":.string(value.name),"states":.compound(states),"version":.int(18153475)])
    }
}
