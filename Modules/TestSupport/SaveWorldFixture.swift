import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel

package struct SaveWorldFixture {
    package static let first = ColumnAddress(x: 0, z: 0)
    package static let second = ColumnAddress(x: 32, z: 0)
    package static let neighbor = ColumnAddress(x: 1, z: 0)
    package static let point = BlockPosition(x: 1, y: 1, z: 1)
    package static let distant = BlockPosition(x: 513, y: 1, z: 1)
    package static let glass = BlockState(name: "minecraft:glass", properties: [:])
    package static let typed: NBT = .compound([
        "byte": .byte(-7), "short": .short(300), "int": .int(70_000), "long": .long(9_000_000_000),
        "float": .float(-0.0), "double": .double(-0.0), "bytes": .bytes(Data([0, 127, 255])),
        "ints": .ints([-1, 2]), "longs": .longs([0, UInt64.max]), "text": .string("Keep me"),
        "empty": .list(type: 4, []), "nested": .list(type: 10, [.compound(["value": .short(8)])]),
    ])

    package let world: URL
    package let original: [ColumnAddress: NBT]
    package let neighborPayload: Data
    package let profile: URL
    package let profileBytes: Data
    package let parent: NBT
    package let poi: NBT

    package init(version: Int = 3955) throws {
        world = try makeTestWorld()
        let reader = AnvilReader(world: world)
        var decoder = NBTReader(try AnvilReader.payload(Self.required(reader.source(Self.first))))
        var template = try Self.fields(decoder.read())
        template["DataVersion"] = .int(Int32(version))
        template["Status"] = .string("minecraft:full")
        template["test:foreign"] = Self.typed
        template["Heightmaps"] = .compound(["WORLD_SURFACE": .longs([9, 8, 7])])
        template["isLightOn"] = .byte(1)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[BlockPosition(x: 2, y: 1, z: 2).index] = 1
        let page = SectionPage(
            y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:chest", properties: [:])], indices: indices)
        let biome: NBT = .compound(["palette": .list(type: 8, [.string("minecraft:plains")]), "test:biome": Self.typed])
        template["sections"] = .list(
            type: 10,
            [
                .compound([
                    "Y": .byte(0), "block_states": AnvilWriter.blockStates(page), "biomes": biome, "test:section": Self.typed,
                    "SkyLight": .bytes(Data(repeating: 255, count: 2048)), "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                ]),
                .compound([
                    "Y": .byte(1),
                    "block_states": .compound([
                        "palette": .list(type: 10, [.compound(["Name": .string("test:ore"), "Properties": .compound(["axis": .string("x")])])])
                    ]),
                    "biomes": biome, "test:section": Self.typed, "SkyLight": .bytes(Data(repeating: 0, count: 2048)),
                ]),
            ])
        var roots: [ColumnAddress: NBT] = [:]
        for address in [Self.first, Self.second, Self.neighbor] {
            var fields = template
            fields["xPos"] = .int(Int32(address.x))
            fields["zPos"] = .int(Int32(address.z))
            let x = address.x * 16
            fields["block_entities"] = .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:chest"), "x": .int(Int32(x + 2)), "y": .int(1), "z": .int(2),
                        "Items": .list(
                            type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "Count": .byte(3), "test:item": Self.typed])]),
                        "test:container": Self.typed,
                    ])
                ])
            let ticks: [NBT] = [Self.tick(x: x + 1), Self.tick(x: x + 2), Self.tick(x: x + 17), .compound(["y": .string("unknown"), "test:tick": Self.typed])]
            fields["block_ticks"] = .list(type: 10, ticks)
            fields["fluid_ticks"] = .list(type: 10, ticks)
            roots[address] = .compound(fields)
        }
        try AnvilWriter.write(try roots.mapValues { try NBTWriter.encode($0) }, to: world.appendingPathComponent("region"))
        original = roots
        neighborPayload = try AnvilReader.payload(Self.required(reader.source(Self.neighbor)))
        parent = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]),
            "test:entity": Self.typed,
            "Passengers": .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:chicken"), "UUID": .ints([5, 6, 7, 8]), "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]),
                        "test:passenger": Self.typed,
                    ])
                ]),
        ])
        let entities: NBT = .compound([
            "DataVersion": .int(Int32(version)), "Position": .ints([0, 0]), "Entities": .list(type: 10, [parent]), "test:root": Self.typed,
        ])
        try AnvilWriter.write([Self.first: try NBTWriter.encode(entities)], to: world.appendingPathComponent("entities"))
        poi = .compound([
            "DataVersion": .int(Int32(version)),
            "Sections": .compound([
                "0": .compound([
                    "Valid": .byte(1),
                    "Records": .list(type: 10, [.compound(["pos": .ints([2, 1, 2]), "type": .string("test:poi"), "test:record": Self.typed])]),
                    "test:section": Self.typed,
                ]),
                "1": .compound(["Valid": .byte(1), "test:section": Self.typed]),
            ]), "test:root": Self.typed,
        ])
        try AnvilWriter.write([Self.first: try NBTWriter.encode(poi)], to: world.appendingPathComponent("poi"))
        let directory = world.appendingPathComponent("playerdata")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        profile = directory.appendingPathComponent("00000001-0000-0002-0000-000300000004.dat")
        profileBytes = try Deflater.encode(NBTWriter.encode(.compound(["DataVersion": .int(Int32(version)), "test:profile": Self.typed])), gzip: true)
        try profileBytes.write(to: profile)
    }

    package static func fields(_ value: NBT) throws -> NBTCompound {
        guard case .compound(let fields) = value else { throw WorldError.invalid("Invalid test compound") }
        return fields
    }

    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw WorldError.invalid("Missing test input") }
        return value
    }

    private static func tick(x: Int) -> NBT {
        .compound(["x": .int(Int32(x)), "y": .int(1), "z": .int(1), "i": .string("test:scheduled"), "t": .int(7), "p": .int(0), "test:tick": typed])
    }

    package func root(_ address: ColumnAddress = Self.first, folder: String = "region") throws -> NBT {
        var reader = NBTReader(try AnvilReader.payload(Self.required(AnvilReader(world: world).source(address, folder: folder))))
        return try reader.read()
    }

    package func relitNeighbor(_ root: NBT? = nil) throws -> NBT {
        var fields = try Self.fields(root ?? Self.required(original[Self.neighbor]))
        fields["isLightOn"] = .byte(0)
        fields["sections"] = .list(
            type: 10,
            try Self.required(fields["sections"]?.items).map { value in
                var section = try Self.fields(value)
                section["SkyLight"] = nil
                section["BlockLight"] = nil
                return .compound(section)
            })
        return .compound(fields)
    }

    package func document(backing: (any DocumentBacking)? = nil) -> WorldDocument {
        let persistence = backing ?? DocumentPersistence.world(world)
        return WorldDocument(world: world, persistence: persistence) { try DocumentPersistence.world(persistence.url).source($0) }
    }

    package func prepareForOpening() throws {
        let metadata: NBT = .compound([
            "Data": .compound([
                "DataVersion": original[Self.first]?["DataVersion"] ?? .int(3955), "LevelName": .string("Test world"),
                "SpawnX": .int(8), "SpawnY": .int(12), "SpawnZ": .int(8),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
    }

    package func edit(_ document: WorldDocument, entities: Bool = true) async throws {
        _ = try await document.fill(BlockSelection(Self.point, Self.point), with: Self.glass, id: UUID())
        _ = try await document.fill(BlockSelection(Self.distant, Self.distant), with: Self.glass, id: UUID())
        if entities {
            var changed = try Self.fields(parent)
            changed["CustomName"] = .string("{\"text\":\"Updated\"}")
            let selection = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
            _ = try await document.edit(
                [
                    RegionEdit(
                        selection: selection, patchingEntities: EntityPatch(before: [parent], after: [.compound(changed)], scoped: false, selected: true))
                ], label: "Entity data", id: UUID())
        }
    }

    package func remove() { try? FileManager.default.removeItem(at: world) }
}
