import Formats
import Foundation
import WorldModel

package enum JigsawExample {
    package static func project(id: String = "structura_demo:rooms", check: () throws -> Void = {}) throws -> JigsawProject {
        let id = try JigsawID.canonical(id)
        let namespace = String(id.split(separator: ":")[0])
        let rooms = namespace + ":rooms"
        var result = JigsawProject(id: id, description: "Structura jigsaw example · five connected rooms · Minecraft 1.21.1")
        let definitions = [
            ("start", ["south"], "minecraft:gold_block"),
            ("hall", ["north", "south"], "minecraft:polished_andesite"),
            ("corner", ["north", "east"], "minecraft:bricks"),
            ("branch", ["north", "east", "south"], "minecraft:blue_terracotta"),
            ("end", ["north"], "minecraft:diamond_block"),
        ]
        for (name, doors, accent) in definitions {
            try check()
            var palette: [BlockState] = [
                .air, try BlockState(identifier: "minecraft:stone_bricks"), try BlockState(identifier: "minecraft:smooth_stone"),
                try BlockState(identifier: "minecraft:oak_planks"), try BlockState(identifier: accent),
            ]
            let size = SIMD3(7, 5, 7)
            var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
            var objects: [BlockEntity] = []
            func index(_ x: Int, _ y: Int, _ z: Int) -> Int { (y * size.z + z) * size.x + x }
            for y in 0..<size.y {
                for z in 0..<size.z {
                    for x in 0..<size.x {
                        indices[index(x, y, z)] = y == 0 ? 2 : y == 4 ? 3 : x == 0 || x == 6 || z == 0 || z == 6 ? 1 : 0
                    }
                }
            }
            indices[index(3, 0, 3)] = 4
            for door in doors {
                let point =
                    switch door {
                    case "north": BlockPosition(x: 3, y: 1, z: 0)
                    case "south": BlockPosition(x: 3, y: 1, z: 6)
                    case "east": BlockPosition(x: 6, y: 1, z: 3)
                    default: BlockPosition(x: 0, y: 1, z: 3)
                    }
                let connector = JigsawConnector(
                    point: point, orientation: door + "_up", name: namespace + ":door", target: namespace + ":door",
                    pool: name == "end" ? "minecraft:empty" : rooms)
                let value = try connector.block()
                indices[index(point.x, point.y, point.z)] = UInt32(palette.count)
                palette.append(value.palette[0])
                objects.append(value.objects[0].moved(to: point))
                indices[index(point.x, point.y + 1, point.z)] = 0
            }
            let value = BlockClipboard(dataVersion: JigsawProfile.dataVersion, size: size, palette: palette, indices: indices, objects: objects)
            try result.put(JigsawPart(id: namespace + ":" + name, clipboard: value, check: check))
        }
        result.pools = [
            JigsawPool(id: namespace + ":start", elements: [JigsawPoolElement(template: namespace + ":start")]),
            JigsawPool(
                id: rooms,
                elements: [
                    JigsawPoolElement(template: namespace + ":hall", weight: 3),
                    JigsawPoolElement(template: namespace + ":corner", weight: 2),
                    JigsawPoolElement(template: namespace + ":branch"),
                    JigsawPoolElement(template: namespace + ":end", weight: 2),
                ]),
        ]
        result.generation.startPool = namespace + ":start"
        result.generation.depth = 4
        result.generation.maximumDistance = 48
        result.generation.spacing = 12
        result.generation.separation = 4
        return result
    }
}
