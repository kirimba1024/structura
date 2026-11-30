import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

extension AnvilReader {
    package func growthVersion(in directory: WorldDirectory? = nil) throws -> (version: Int, dimension: String, height: WorldHeight) {
        let info = try dimensionInfo(in: directory)
        try Self.requireGrowthVersion(info.version)
        return info
    }

    static func requireGrowthVersion(_ version: Int) throws {
        guard JavaWriteSupport.worldVersions.contains(version) else {
            throw WorldError.invalid("New empty columns support Java 1.18–\(MinecraftTarget.name) dimensions")
        }
    }

    package func dimensionInfo(in directory: WorldDirectory? = nil) throws -> (version: Int, dimension: String, height: WorldHeight) {
        let directory = try directory ?? WorldDirectory(world)
        let root = try WorldMetadata.read(directory.root.appendingPathComponent("level.dat"))
        return try Self.dimensionInfo(in: directory, level: root)
    }

    static func dimensionInfo(in directory: WorldDirectory, level root: NBT) throws -> (version: Int, dimension: String, height: WorldHeight) {
        guard let version = root["Data"]?["DataVersion"]?.integer, version > 0 else { throw WorldError.invalid("level.dat has no valid DataVersion") }
        let height = try WorldHeight.read(directory, level: root)
        return (version, directory.dimension.id, height)
    }

    package func creationBiomes() throws -> NBT {
        let directory = try WorldDirectory(world)
        let root = try WorldMetadata.read(directory.root.appendingPathComponent("level.dat"))
        let generator = root["Data"]?["WorldGenSettings"]?["dimensions"]?[directory.dimension.id]?["generator"]
        let value: NBT?
        if generator?["type"]?.text == "minecraft:flat" {
            value = generator?["settings"]?["biome"]
        } else if generator?["biome_source"]?["type"]?.text == "minecraft:fixed" {
            value = generator?["biome_source"]?["biome"]
        } else {
            value = nil
        }
        if let value {
            guard let name = value.text else { throw WorldError.invalid("The saved uniform biome must be an identifier") }
            let identifier = ResourceIdentifier(name)
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_.-")
            guard !identifier.namespace.isEmpty, !identifier.path.isEmpty, identifier.namespace.unicodeScalars.allSatisfy(allowed.contains),
                identifier.path.unicodeScalars.allSatisfy(allowed.union(CharacterSet(charactersIn: "/")).contains)
            else {
                throw WorldError.invalid("Invalid saved uniform biome identifier")
            }
            return .compound(["palette": .list(type: 8, [.string(identifier.identifier)])])
        }
        return try AnvilWriter.defaultBiomes(directory.dimension.id)
    }
}

extension AnvilWriter {
    package static func emptyRoot(_ column: ChunkColumn, dimension: String, height: WorldHeight? = nil, biomes: NBT? = nil) throws -> NBT {
        for page in column.sections.values { try LegacyBlockContext.validateGameOutput(page.palette) }
        let bottom = height.map { $0.minimum / 16 } ?? (dimension == "minecraft:overworld" ? -4 : 0)
        let top = height.map { $0.maximum / 16 } ?? (dimension == "minecraft:overworld" ? 20 : 16)
        let biomes = try biomes ?? defaultBiomes(dimension)
        let sections: [NBT] = (bottom..<top).map { y in
            .compound([
                "Y": .byte(Int8(y)), "block_states": .compound(["palette": .list(type: 10, [BlockState.air.nbt])]),
                "biomes": biomes,
            ])
        }
        return .compound([
            "DataVersion": .int(Int32(column.dataVersion)), "xPos": .int(Int32(column.address.x)), "zPos": .int(Int32(column.address.z)),
            "yPos": .int(Int32(bottom)), "Status": .string("minecraft:full"), "LastUpdate": .long(0), "InhabitedTime": .long(0), "isLightOn": .byte(0),
            "sections": .list(type: 10, sections), "block_entities": .list(type: 10, []), "block_ticks": .list(type: 10, []),
            "fluid_ticks": .list(type: 10, []),
            "structures": .compound(["starts": .compound([:]), "References": .compound([:])]), "Heightmaps": .compound([:]),
        ])
    }

    package static func defaultBiomes(_ dimension: String?) throws -> NBT {
        let name: String
        switch dimension {
        case "minecraft:overworld": name = "minecraft:plains"
        case "minecraft:the_nether": name = "minecraft:nether_wastes"
        case "minecraft:the_end": name = "minecraft:the_end"
        default: throw WorldError.invalid("Cannot assign a biome without saved biome data or a supported dimension")
        }
        return .compound(["palette": .list(type: 8, [.string(name)])])
    }
}
