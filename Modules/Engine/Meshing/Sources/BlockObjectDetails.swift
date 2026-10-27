import Voxel
import Minecraft
import Assets
import WorldModel
import Foundation

package struct BlockObjectDetails {
    package let library: ObjectModels
    package static let colorNames = ["white","orange","magenta","light_blue","yellow","lime","pink","gray","light_gray","cyan","purple","blue","brown","green","red","black"]
    package static let dyes: [UInt32] = [0xfff0f0f0,0xff2680f9,0xffbd4cc7,0xffd8b23a,0xff2ed8fe,0xff19c780,0xffaa8df3,0xff393847,
        0xff979d9d,0xff8b9c16,0xffb02e89,0xffaa3c3c,0xff284d83,0xff1d5e5e,0xff262eb0,0xff1d1b1d].map(MaterialLibrary.linearTint)

    package static func orient(_ parts: [ObjectQuad],state: BlockState) -> [ObjectQuad] {
        let angle: Float = state.name.hasSuffix("shulker_box") ? 0 :
            Float(state.properties["rotation"] ?? "").map { $0*22.5 } ??
            Float(BlockDirection(rawValue: state.properties["facing"] ?? "north")?.quarterTurnsFromNorth ?? 0)*90
        return parts.map { $0.rotated(degrees: angle) }
    }

    package func apply(_ original: [ObjectQuad],state: BlockState,data: NBT?,approximate: inout Set<String>) -> [ObjectQuad] {
        guard let data else { return original }
        let name = state.name.minecraftPath
        guard let faces = library.blocks[name]?[library.key(state)] else { return original }
        var result = original
        if name == "decorated_pot" {
            let sherds = data["sherds"]?.items.compactMap(\.text) ?? []
            if sherds.count == 4 {
                for i in 0..<min(4,faces.count) {
                    let sherd = sherds[i].minecraftPath
                    let texture = sherd.hasSuffix("_pottery_sherd") ? "entity/decorated_pot/"+sherd.replacingOccurrences(of: "_pottery_sherd",with: "_pottery_pattern") : faces[i].texture
                    if library.atlas.tiles[texture] != nil { result[i] = ObjectModels.bake(faces[i],atlas: library.atlas,texture: texture) }
                    else { approximate.insert("Pot decoration: "+sherd) }
                }
            }
        }
        if name.contains("banner") {
            let patterns = (data["patterns"] ?? data["Patterns"])?.items ?? []
            for (depth,pattern) in patterns.prefix(16).enumerated() {
                let patternName = (pattern["pattern"]?.text ?? pattern["Pattern"]?.text ?? "").minecraftPath
                let texture = "entity/banner/"+patternName
                let color = pattern["color"]?.text.flatMap { Self.colorNames.firstIndex(of: $0) } ?? max(0,min(15,pattern["Color"]?.integer ?? 0))
                guard library.atlas.tiles[texture] != nil else { approximate.insert("Banner pattern: "+patternName); continue }
                for index in 0..<min(6,faces.count) where ["north","south"].contains(faces[index].direction) {
                    let offset = Float(depth+1)*0.15/16*(faces[index].direction == "north" ? -1 : 1)
                    result.append(ObjectModels.bake(faces[index],atlas: library.atlas,texture: texture,tint: Self.dyes[color])
                        .translated(SIMD3(0,0,offset)))
                }
            }
        }
        if name.hasSuffix("_sign") {
            result.append(contentsOf: SignText(library: library).quads(state: state,data: data,approximate: &approximate))
        }
        return result
    }
    package init(library: ObjectModels) {
        self.library = library
    }
}
