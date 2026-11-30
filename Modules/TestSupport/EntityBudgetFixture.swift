import Foundation
import WorldModel

package enum EntityBudgetFixture {
    package static func display(_ index: Int, count: Int, owner: ColumnAddress = .init(x: 0, z: 0)) -> NBT {
        .compound([
            "id": .string("minecraft:text_display"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
            "Pos": .list(type: 6, [.double(Double(owner.x * 16) + 1.5), .double(100), .double(Double(owner.z * 16) + 1.5)]),
            "Rotation": .list(type: 5, [.float(0), .float(0)]),
            "text": .string("{\"text\":\"" + String(repeating: "X", count: count) + "\",\"bold\":true}"), "shadow": .byte(1),
        ])
    }

    package static func columns(long: Bool, owner: ColumnAddress = .init(x: 0, z: 0)) throws -> [ColumnAddress: ChunkColumn] {
        var nodes = (0..<10).map { display($0, count: $0 == 9 && !long ? 1 : 4096, owner: owner) }
        nodes.append(
            .compound([
                "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 100]),
                "Pos": .list(type: 6, [.double(Double(owner.x * 16) + 8.5), .double(2), .double(Double(owner.z * 16) + 8.5)]),
                "Rotation": .list(type: 5, [.float(0), .float(0)]), "Health": .float(10),
                "ForeignLong": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 4, []),
            ]))
        var states: [BlockPosition: BlockState] = [:]
        for z in 0..<16 {
            for x in 0..<16 { states[.init(x: owner.x * 16 + x, y: 1, z: owner.z * 16 + z)] = BlockState(name: "minecraft:stone", properties: [:]) }
        }
        var result = MeshColumnsFixture.columns(states, around: .init(x: owner.x * 16 + 8, y: 2, z: owner.z * 16 + 8)) { _ in 0 }
        result[owner]?.entities = try WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: owner)
        return result
    }
}
