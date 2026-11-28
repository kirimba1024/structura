import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class VillagerBrainReferenceBugTests: XCTestCase {
    func testAreaCopyKeepsTheVillagerBoundToTheCopiedHomeAndWorkplace() async throws {
        try await placement(name: "area-copy", move: false, selected: false)
    }

    func testAreaMoveKeepsTheVillagerBoundToTheMovedHomeAndWorkplace() async throws {
        try await placement(name: "area-move", move: true, selected: false)
    }

    func testSelectedVillagerMoveKeepsItsExternalHomeAndWorkplace() async throws {
        try await placement(name: "selected-move", move: true, selected: true)
    }

    func testPlacementInAnotherDimensionRetargetsLocalMemoriesAndKeepsAnExternalAddress() async throws {
        let fixture = try VillagerReferenceWorld()
        defer { fixture.remove() }
        let source = fixture.document()
        let captured = try await source.copy(SelectionRequest(selection: VillagerReferenceWorld.area), id: UUID())
        var value = captured.value
        let root = try XCTUnwrap(value.entities?.first)
        let external = NBT.compound(["value": .compound(["dimension": .string("minecraft:the_nether"), "pos": .ints([100, 60, 100])])])
        value.entities = [try NBTPath(components: [.key("Brain"), .key("memories"), .key("minecraft:job_site")]).replacing(in: root, with: external)]
        let nether = fixture.world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether, withIntermediateDirectories: true)
        let terrain = try XCTUnwrap(AnvilReader(world: fixture.world).source(.init(x: 2, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(terrain))
        var fields = try SaveWorldFixture.fields(reader.read())
        fields["xPos"] = .int(0)
        try AnvilWriter.write([ColumnAddress(x: 0, z: 0): NBTWriter.encode(.compound(fields))], to: nether.appendingPathComponent("region"))
        let levelFile = fixture.world.appendingPathComponent("level.dat")
        var level = try SaveWorldFixture.fields(WorldMetadata.read(levelFile))
        var data = try SaveWorldFixture.fields(XCTUnwrap(level["Data"]))
        var settings = try SaveWorldFixture.fields(XCTUnwrap(data["WorldGenSettings"]))
        var dimensions = try SaveWorldFixture.fields(XCTUnwrap(settings["dimensions"]))
        dimensions["minecraft:the_nether"] = .compound([
            "type": .string("minecraft:the_nether"),
            "generator": .compound([
                "type": .string("minecraft:noise"), "settings": .string("minecraft:nether"),
                "biome_source": .compound(["type": .string("minecraft:multi_noise"), "preset": .string("minecraft:nether")]),
            ]),
        ])
        settings["dimensions"] = .compound(dimensions)
        data["WorldGenSettings"] = .compound(settings)
        level["Data"] = .compound(data)
        try Deflater.encode(NBTWriter.encode(.compound(level)), gzip: true).write(to: levelFile)
        let backing = DocumentPersistence.world(nether)
        let document = WorldDocument(world: nether, persistence: backing) { try backing.source($0) }
        let plan = PlacementPlan(clipboard: value, origin: .init(x: 0, y: 1, z: 0))
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        _ = try await document.save()
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertTrue(try backing.source(.init(x: 0, z: 0))?.column.entities.isEmpty == true)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        let saved = try XCTUnwrap(backing.source(.init(x: 0, z: 0))?.column.entities.first?.data)
        for (key, point) in VillagerReferenceWorld.anchors {
            let expected = key == "minecraft:job_site" ? BlockPosition(x: 100, y: 60, z: 100) : point - VillagerReferenceWorld.area.lower + SIMD3(0, 1, 0)
            let memory = saved["Brain"]?["memories"]?[key]?["value"]
            XCTAssertEqual(memory?["dimension"], .string("minecraft:the_nether"))
            XCTAssertEqual(memory?["pos"], .ints([Int32(expected.x), Int32(expected.y), Int32(expected.z)]))
        }
        try emit(saved, name: "nether")
    }

    func testCopyToAnIndependentStructureLocalizesItsVillagerReferences() async throws {
        let fixture = try VillagerReferenceWorld()
        defer { fixture.remove() }
        let document = fixture.document()
        let captured = try await document.copy(SelectionRequest(selection: VillagerReferenceWorld.area), id: UUID())
        XCTAssertEqual(captured.value.anchorScope, .structureIn("minecraft:overworld"))
        let file = fixture.world.appendingPathComponent("isolated.nbt")
        let source = try StructureSource(value: captured.value, file: file)
        let backing = DocumentPersistence.structure(source)
        let isolated = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        _ = try await isolated.readSelection(SelectionRequest(selection: source.bounds))
        _ = try await isolated.save(destination: backing)
        let saved = try XCTUnwrap(StructureSource(file: file).clipboard.entities?.first)
        XCTAssertEqual(try EntityTree.position(saved), SIMD3(1.5, 0, 1.5))
        XCTAssertEqual(saved["foreign"], fixture.entity["foreign"])
        let status = await isolated.status()
        XCTAssertFalse(status.isDirty)
        try emit(saved, name: "isolate")
        for (key, point) in VillagerReferenceWorld.anchors {
            let local = point - VillagerReferenceWorld.area.lower
            XCTAssertEqual(saved["Brain"]?["memories"]?[key]?["value"]?["pos"], .ints([Int32(local.x), Int32(local.y), Int32(local.z)]), key)
        }
    }

    func testCopyFromOpenNetherKeepsRelativeVillagerHomeWhenLevelDatIsMissing() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let manager = FileManager.default
        let dimension = fixture.world.appendingPathComponent("DIM-1", isDirectory: true)
        try manager.createDirectory(at: dimension, withIntermediateDirectories: false)
        try manager.moveItem(at: fixture.world.appendingPathComponent("region"), to: dimension.appendingPathComponent("region"))
        let home: NBT = .compound(["value": .compound(["dimension": .string("minecraft:the_nether"), "pos": .ints([5, 1, 4])])])
        let external: NBT = .compound([
            "value": .compound(["dimension": .string("minecraft:overworld"), "pos": .ints([100, 60, 100]), "foreign": SaveWorldFixture.typed])
        ])
        let villager: NBT = .compound([
            "id": .string("minecraft:villager"), "UUID": .ints([11, 12, 13, 14]),
            "Pos": .list(type: 6, [.double(3.5), .double(1), .double(3.5)]),
            "Brain": .compound(["memories": .compound(["minecraft:home": home, "minecraft:job_site": external])]),
        ])
        let entities: NBT = .compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [villager])])
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(entities)], to: dimension.appendingPathComponent("entities"))

        let opened = try DocumentOpening(dimension, region: nil, paletteIndex: 0)
        XCTAssertEqual(opened.dimensionID, "minecraft:the_nether")
        let backing = opened.persistence
        let document = WorldDocument(world: opened.world, persistence: backing) { try backing.source($0) }
        try manager.moveItem(at: fixture.world.appendingPathComponent("level.dat"), to: fixture.world.appendingPathComponent("temporary-level.dat"))
        XCTAssertThrowsError(try WorldDirectory(opened.world))

        let selection = BlockSelection(.init(x: 2, y: 1, z: 2), .init(x: 6, y: 1, z: 6))
        let copied = try await document.copy(SelectionRequest(selection: selection), id: UUID()).value
        let file = fixture.world.appendingPathComponent("copied.nbt")
        let source = try StructureSource(value: copied, file: file)
        try source.encoded(copied, to: file).write(to: file)

        let reopened = try StructureSource(file: file).clipboard
        XCTAssertEqual(reopened.anchorScope, .structureIn("minecraft:the_nether"))
        let memories = try XCTUnwrap(reopened.entities?.first?["Brain"]?["memories"])
        XCTAssertEqual(memories["minecraft:home"]?["value"], .compound(["dimension": .string("minecraft:the_nether"), "pos": .ints([3, 0, 2])]))
        XCTAssertEqual(memories["minecraft:job_site"], external)
    }

    private func placement(name: String, move: Bool, selected: Bool) async throws {
        let fixture = try VillagerReferenceWorld()
        defer { fixture.remove() }
        let document = fixture.document()
        let original = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(.init(x: 0, z: 0))?.column.entities.first)
        let point = try EntityTree.block(original.data)
        let selection = selected ? BlockSelection(point, point) : VillagerReferenceWorld.area
        let request = SelectionRequest(selection: selection, entity: selected ? original : nil)
        let captured = try await document.copy(request, id: UUID())
        XCTAssertEqual(captured.value.anchorScope, selected ? .entity : .structureIn("minecraft:overworld"))
        let delta = SIMD3(32, 0, 0)
        let plan = PlacementPlan(clipboard: captured.value, origin: selection.lower + delta, source: move ? captured : nil, blocks: !selected)
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        _ = try await document.save()
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let reader = DocumentPersistence.world(fixture.world)
        var entities: [WorldEntity] = []
        for address in [ColumnAddress(x: 0, z: 0), ColumnAddress(x: 2, z: 0)] {
            entities += try reader.source(address)?.column.entities ?? []
        }
        XCTAssertEqual(entities.count, move ? 1 : 2)
        let expectedPosition = original.position + SIMD3(32, 0, 0)
        let saved = try XCTUnwrap(entities.first { $0.position == expectedPosition })
        XCTAssertEqual(saved.id, "minecraft:villager")
        XCTAssertEqual(saved.dataVersion, 3955)
        XCTAssertEqual(saved.data["foreign"], fixture.entity["foreign"])
        XCTAssertEqual(saved.data["Brain"]?["memories"]?["minecraft:last_slept"], fixture.entity["Brain"]?["memories"]?["minecraft:last_slept"])
        if move {
            XCTAssertEqual(EntityIdentity(saved.data), EntityIdentity(original.data))
        } else {
            XCTAssertNotEqual(EntityIdentity(saved.data), EntityIdentity(original.data))
        }
        if !selected {
            for (_, point) in VillagerReferenceWorld.anchors {
                let next = point + delta
                let column = try XCTUnwrap(reader.source(next.column)?.column)
                let page = try XCTUnwrap(column.sections[next.section])
                XCTAssertEqual(page.state(next.x & 15, next.y & 15, next.z & 15).name, fixture.blocks[point]?.name)
                if move {
                    let source = try XCTUnwrap(reader.source(point.column)?.column.sections[point.section])
                    XCTAssertTrue(source.state(point.x & 15, point.y & 15, point.z & 15).isAir)
                }
            }
        }
        try emit(saved.data, name: name)
        print("BRAIN_REFERENCE case=\(name) position=\(saved.position) dirty=\(status.isDirty)")
        for (key, point) in VillagerReferenceWorld.anchors {
            let expected = selected ? point : point + delta
            let value = saved.data["Brain"]?["memories"]?[key]?["value"]
            XCTAssertEqual(value?["dimension"], .string("minecraft:overworld"))
            XCTAssertEqual(value?["pos"], .ints([Int32(expected.x), Int32(expected.y), Int32(expected.z)]), key)
        }
    }

    private func emit(_ entity: NBT, name: String) throws {
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_BRAIN_PROBE"] {
            try NBTWriter.encode(entity).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".nbt"))
        }
    }
}

private struct VillagerReferenceWorld {
    static let area = BlockSelection(BlockPosition(x: 2, y: 1, z: 2), BlockPosition(x: 5, y: 3, z: 5))
    static let anchors: [String: BlockPosition] = [
        "minecraft:home": BlockPosition(x: 5, y: 1, z: 4),
        "minecraft:job_site": BlockPosition(x: 4, y: 1, z: 3),
        "minecraft:meeting_point": BlockPosition(x: 4, y: 1, z: 5),
        "minecraft:potential_job_site": BlockPosition(x: 4, y: 1, z: 3),
    ]
    let world: URL
    let entity: NBT
    let blocks: [BlockPosition: BlockState]

    init() throws {
        world = try makeTestWorld()
        blocks = [
            BlockPosition(x: 4, y: 1, z: 4): try BlockCatalog.resolve("red_bed[facing=east,occupied=false,part=foot]"),
            Self.anchors["minecraft:home"]!: try BlockCatalog.resolve("red_bed[facing=east,occupied=false,part=head]"),
            Self.anchors["minecraft:job_site"]!: try BlockCatalog.resolve("lectern[facing=north,has_book=false,powered=false]"),
            Self.anchors["minecraft:meeting_point"]!: try BlockCatalog.resolve("bell[attachment=floor,facing=north,powered=false]"),
        ]
        let memories = Self.anchors.mapValues { point in
            NBT.compound(["value": .compound(["dimension": .string("minecraft:overworld"), "pos": .ints([Int32(point.x), Int32(point.y), Int32(point.z)])])])
        }.merging(["minecraft:last_slept": .compound(["value": .long(1200)])]) { old, _ in old }
        entity = .compound([
            "id": .string("minecraft:villager"), "UUID": .ints([11, 12, 13, 14]),
            "Pos": .list(type: 6, [.double(3.5), .double(1), .double(3.5)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
            "Health": .float(20), "PersistenceRequired": .byte(1), "Age": .int(0), "Xp": .int(10),
            "VillagerData": .compound(["type": .string("minecraft:plains"), "profession": .string("minecraft:librarian"), "level": .int(2)]),
            "Brain": .compound(["memories": .compound(NBTCompound(memories))]),
            "foreign": .compound([
                "pos": .ints([5, 1, 4]), "dimension": .string("minecraft:overworld"), "long": .long(9_007_199_254_740_993), "empty": .list(type: 4, []),
            ]),
        ])
        do {
            let input = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
            var decoder = NBTReader(try AnvilReader.payload(input))
            let base = try SaveWorldFixture.fields(decoder.read())
            var roots: [ColumnAddress: Data] = [:]
            for x in [0, 2] {
                let address = ColumnAddress(x: x, z: 0)
                var fields = base
                var palette: [BlockState] = [.air, try BlockCatalog.resolve("stone")]
                var indices = [UInt16](repeating: 0, count: 4096)
                for z in 0..<16 { for xx in 0..<16 { indices[BlockPosition(x: xx, y: 0, z: z).index] = 1 } }
                var objects: [NBT] = []
                if x == 0 {
                    for point in blocks.keys.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
                        let state = blocks[point]!
                        indices[point.index] = UInt16(palette.count)
                        palette.append(state)
                        let id = state.name.contains("bed") ? "minecraft:bed" : state.name
                        objects.append(BlockEntity(position: point, data: .compound(["id": .string(id)])).moved(to: point).data)
                    }
                }
                let page = SectionPage(y: 0, palette: palette, indices: indices)
                fields["DataVersion"] = .int(3955)
                fields["xPos"] = .int(Int32(x))
                fields["Status"] = .string("minecraft:full")
                fields["sections"] = .list(
                    type: 10,
                    [
                        .compound([
                            "Y": .byte(0), "block_states": AnvilWriter.blockStates(page),
                            "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                        ])
                    ])
                fields["block_entities"] = .list(type: 10, objects)
                fields["block_ticks"] = .list(type: 10, [])
                fields["fluid_ticks"] = .list(type: 10, [])
                roots[address] = try NBTWriter.encode(.compound(fields))
            }
            try AnvilWriter.write(roots, to: world.appendingPathComponent("region"))
            let container: NBT = .compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [entity])])
            try AnvilWriter.write([ColumnAddress(x: 0, z: 0): NBTWriter.encode(container)], to: world.appendingPathComponent("entities"))
            let level: NBT = .compound([
                "Data": .compound([
                    "DataVersion": .int(3955), "Version": .compound(["Id": .int(3955), "Name": .string("1.21.1"), "Snapshot": .byte(0)]),
                    "DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla")]), "Disabled": .list(type: 8, [])]),
                    "WorldGenSettings": .compound([
                        "dimensions": .compound([
                            "minecraft:overworld": .compound([
                                "type": .string("minecraft:overworld"),
                                "generator": .compound([
                                    "type": .string("minecraft:noise"), "settings": .string("minecraft:overworld"),
                                    "biome_source": .compound(["type": .string("minecraft:multi_noise"), "preset": .string("minecraft:overworld")]),
                                ]),
                            ])
                        ])
                    ]),
                ])
            ])
            try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_BRAIN_PROBE"] {
                try NBTWriter.encode(entity).write(to: URL(fileURLWithPath: directory).appendingPathComponent("baseline.nbt"))
            }
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    func document() -> WorldDocument {
        let backing = DocumentPersistence.world(world)
        return WorldDocument(world: world, persistence: backing) { try backing.source($0) }
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
