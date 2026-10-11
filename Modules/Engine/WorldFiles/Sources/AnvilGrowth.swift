import Voxel
import Meshing
import MapsCore
import Minecraft
import WorldModel
import Foundation

extension AnvilReader {
    package func growthVersion() throws -> (version: Int,dimension: String,height: WorldHeight) {
        let info = try dimensionInfo()
        guard JavaWriteSupport.worldVersions.contains(info.version) else { throw WorldError.invalid("New empty columns support Java 1.18–\(MinecraftTarget.name) dimensions") }
        return info
    }

    package func dimensionInfo() throws -> (version: Int,dimension: String,height: WorldHeight) {
        let directory = try WorldDirectory(world)
        let root = try WorldMetadata.read(directory.root.appendingPathComponent("level.dat"))
        guard let version = root["Data"]?["DataVersion"]?.integer,version > 0 else { throw WorldError.invalid("level.dat has no valid DataVersion") }
        let height = try WorldHeight.read(directory,level: root)
        return (version,directory.dimension.id,height)
    }
}

extension AnvilWriter {
    package static func emptyRoot(_ column: ChunkColumn,dimension: String,height: WorldHeight? = nil) -> NBT {
        let bottom = height.map { $0.minimum/16 } ?? (dimension == "minecraft:overworld" ? -4 : 0)
        let top = height.map { $0.maximum/16 } ?? (dimension == "minecraft:overworld" ? 20 : 16)
        let biome = dimension == "minecraft:the_nether" ? "minecraft:nether_wastes" : dimension == "minecraft:the_end" ? "minecraft:the_end" : "minecraft:plains"
        let sections: [NBT] = (bottom..<top).map { y in
            .compound(["Y":.byte(Int8(y)),"block_states":.compound(["palette":.list(type: 10,[BlockState.air.nbt])]),
                "biomes":.compound(["palette":.list(type: 8,[.string(biome)])])])
        }
        return .compound(["DataVersion":.int(Int32(column.dataVersion)),"xPos":.int(Int32(column.address.x)),"zPos":.int(Int32(column.address.z)),
            "yPos":.int(Int32(bottom)),"Status":.string("minecraft:full"),"LastUpdate":.long(0),"InhabitedTime":.long(0),"isLightOn":.byte(0),
            "sections":.list(type: 10,sections),"block_entities":.list(type: 10,[]),"block_ticks":.list(type: 10,[]),"fluid_ticks":.list(type: 10,[]),
            "structures":.compound(["starts":.compound([:]),"References":.compound([:])]),"Heightmaps":.compound([:])])
    }
}
