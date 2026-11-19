import Formats
import Foundation
import WorldFiles
import WorldModel

package struct EntityLightFixture: Sendable {
    package let owner: ColumnAddress
    package let target: ColumnAddress
    package let root: NBT
    package let entities: [WorldEntity]
    package var columns: [ColumnAddress: ChunkColumn]

    package init(
        owner: ColumnAddress = .init(x: 0, z: 0), passengerX: Double = 16.25, passengerZ: Double = 8.25,
        y: Double = 15.25, ownerLight: UInt8 = 0x30, neighborLight: UInt8 = 0xc0, passengers: Int = 1
    ) throws {
        guard (1...16).contains(passengers) else { throw WorldError.invalid("Invalid entity light fixture size") }
        self.owner = owner
        let x = Double(owner.x * 16)
        let z = Double(owner.z * 16)
        let point = BlockPosition(x: owner.x * 16 + 8, y: Int(floor(y)), z: owner.z * 16 + 8)
        target = BlockPosition(x: Int(floor(x + passengerX)), y: point.y, z: Int(floor(z + passengerZ))).column
        func entity(_ index: Int, x: Double, z: Double) -> NBT {
            .compound([
                "id": .string("minecraft:zombie"), "UUID": .ints([42, 0, 0, Int32(index)]),
                "Pos": .list(type: 6, [.double(x), .double(y), .double(z)]),
                "Rotation": .list(type: 5, [.float(0), .float(0)]), "Health": .float(20),
                "Foreign": .long(9_007_199_254_740_993),
            ])
        }
        guard case .compound(var fields) = entity(0, x: x + 8.25, z: z + 8.25) else {
            throw WorldError.invalid("Invalid entity light fixture root")
        }
        fields["Passengers"] = .list(type: 10, (1...passengers).map { entity($0, x: x + passengerX, z: z + passengerZ) })
        root = .compound(fields)
        entities = try WorldEntity.read(.list(type: 10, [root]))
        var prepared = MeshColumnsFixture.columns([:], around: point) { $0.column == owner ? ownerLight : neighborLight }
        prepared[owner]?.entities = entities
        columns = prepared
    }

    package func makeWorld() throws -> URL {
        let world = try makeTestWorld()
        do {
            try AnvilWriter.write(try columns.mapValues { try NBTWriter.encode(Self.terrain($0)) }, to: world.appendingPathComponent("region"))
            let saved: NBT = .compound([
                "DataVersion": .int(3955), "Position": .ints([Int32(owner.x), Int32(owner.z)]), "Entities": .list(type: 10, [root]),
            ])
            try AnvilWriter.write([owner: NBTWriter.encode(saved)], to: world.appendingPathComponent("entities"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    package static func terrain(_ column: ChunkColumn) throws -> NBT {
        let sections = (column.light ?? [:]).keys.sorted().map { y -> NBT in
            var fields: [String: NBT] = [
                "Y": .byte(Int8(y)),
                "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])]),
            ]
            if let sky = column.light?[y]?.sky { fields["SkyLight"] = .bytes(sky) }
            if let block = column.light?[y]?.block { fields["BlockLight"] = .bytes(block) }
            return .compound(fields)
        }
        return .compound([
            "DataVersion": .int(3955), "xPos": .int(Int32(column.address.x)), "zPos": .int(Int32(column.address.z)), "yPos": .int(-1),
            "Status": .string("minecraft:full"), "isLightOn": .byte(1), "sections": .list(type: 10, sections),
            "Foreign": .long(9_007_199_254_740_993),
        ])
    }
}
