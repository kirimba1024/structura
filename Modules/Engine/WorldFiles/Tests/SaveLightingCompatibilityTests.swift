import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class SaveLightingCompatibilityTests: XCTestCase {
    func testContainerPreviewApplySaveAndUndoKeepCompatibleLightAcrossARegionSeam() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveLightFixture(name: "metadata-\(version)", version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let files = try fixture.files()
            XCTAssertEqual(fixture.original[fixture.second]?.savedLight(x: 0, y: 2, z: 8), 0xfe)
            XCTAssertEqual(fixture.original[fixture.first]?.motionBlocking?.count, 256)
            let prepared = try await document.prepareEdit([try await fixture.metadataEdit(document)], label: "Inventory", context: Set(fixture.addresses))
            XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
            XCTAssertTrue(prepared.edit.command.pages.allSatisfy { $0.after.changedCells == nil })
            for address in fixture.addresses {
                XCTAssertTrue(prepared.before[address]?.light == fixture.original[address]?.light)
                XCTAssertTrue(prepared.after[address]?.light == fixture.original[address]?.light, "Metadata preview discarded saved light at \(address)")
                XCTAssertTrue(prepared.after[address]?.motionBlocking == fixture.original[address]?.motionBlocking, "Metadata preview discarded the heightmap")
            }
            XCTAssertEqual(try fixture.files(), files)
            _ = try await document.apply(prepared.edit, id: UUID())
            try await fixture.assertCompatible(document)
            _ = try await document.fill(BlockSelection(fixture.emitter, fixture.emitter), with: .air, id: UUID())
            for address in fixture.addresses {
                let column = try await document.column(address)
                if version == 3955, address != fixture.far {
                    XCTAssertEqual(column?.savedLight(x: address.x * 16, y: fixture.emitter.y, z: fixture.emitter.z), 0xf0)
                } else {
                    XCTAssertEqual(column?.light, fixture.original[address]?.light)
                }
            }
            _ = try await document.undo(id: UUID())
            try await fixture.assertCompatible(document)
            XCTAssertEqual(try fixture.files(), files)
            for step in ["after-save", "undo-save", "redo-save"] {
                if step == "undo-save" { _ = try await document.undo(id: UUID()) }
                if step == "redo-save" { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                try await fixture.assertCompatible(document)
                try await fixture.assertCompatible(fixture.document())
                try fixture.capture(step)
                let root = try fixture.root(fixture.first)
                XCTAssertTrue(root["sections"] == fixture.roots[fixture.first]?["sections"], "Metadata Save changed section NBT")
                XCTAssertEqual(root["isLightOn"], .byte(1))
                XCTAssertEqual(root["Heightmaps"], fixture.roots[fixture.first]?["Heightmaps"])
                XCTAssertEqual(root["test:foreign"], SaveWorldFixture.typed)
                let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(fixture.first)?.blockEntities.first)
                XCTAssertEqual(saved.data["test:container"], SaveWorldFixture.typed)
                XCTAssertEqual(saved.data["CustomName"], .string(step == "undo-save" ? "{\"text\":\"Original\"}" : "{\"text\":\"Changed\"}"))
                XCTAssertEqual(try fixture.payload(fixture.second), fixture.neighborPayload)
                XCTAssertEqual(try fixture.payload(fixture.far), fixture.farPayload)
            }
        }
    }

    func testBlockChangeRecalculatesDisplayLightAndLeavesSavedRelightingToMinecraft() async throws {
        let fixture = try SaveLightFixture(name: "blocks-3955")
        defer { fixture.remove() }
        let document = fixture.document()
        let prepared = try await document.prepareEdit(
            [RegionEdit(selection: .init(fixture.emitter, fixture.emitter), state: .air)],
            label: "Remove light source", context: Set(fixture.addresses))
        for address in [fixture.first, fixture.second] {
            XCTAssertTrue(prepared.before[address]?.light == fixture.original[address]?.light)
            XCTAssertEqual(prepared.after[address]?.savedLight(x: address.x * 16, y: fixture.emitter.y, z: fixture.emitter.z), 0xf0)
        }
        XCTAssertNil(prepared.after[fixture.first]?.motionBlocking)
        XCTAssertTrue(prepared.after[fixture.second]?.motionBlocking == fixture.original[fixture.second]?.motionBlocking)
        XCTAssertTrue(prepared.after[fixture.far]?.light == fixture.original[fixture.far]?.light)
        _ = try await document.apply(prepared.edit, id: UUID())
        _ = try await document.save()
        let shown = try await document.column(fixture.first)
        XCTAssertEqual(shown?.savedLight(x: fixture.emitter.x, y: fixture.emitter.y, z: fixture.emitter.z), 0xf0)
        try fixture.capture("after-save")
        let root = try fixture.root(fixture.first)
        XCTAssertEqual(root["isLightOn"], .byte(0))
        XCTAssertTrue(root["sections"]?.items.allSatisfy { $0["SkyLight"] == nil && $0["BlockLight"] == nil } == true)
        XCTAssertEqual(try fixture.root(fixture.second)["isLightOn"], .byte(0))
        XCTAssertTrue(try fixture.root(fixture.second)["sections"]!.items.allSatisfy { $0["SkyLight"] == nil && $0["BlockLight"] == nil })
        XCTAssertEqual(try fixture.payload(fixture.far), fixture.farPayload)
        let reopened = fixture.document()
        let saved = try await reopened.column(fixture.first)
        XCTAssertNil(saved?.light)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(fixture.first)
        XCTAssertEqual(restored?.light, fixture.original[fixture.first]?.light)
        let neighbour = try await document.column(fixture.second)
        XCTAssertNil(neighbour?.light)
        _ = try await document.save()
        try fixture.capture("undo-save")
        XCTAssertEqual(try fixture.root(fixture.first)["isLightOn"], .byte(0))
    }

    func testMetadataSaveDoesNotPromoteUntrustedOrMalformedLightToKnown() async throws {
        let cases: [(String, Int8?, Bool)] = [("missing-ready-flag", nil, false), ("not-ready", 0, false), ("malformed", 1, true)]
        for (name, flag, malformed) in cases {
            let fixture = try SaveLightFixture(name: name, lightFlag: flag, malformed: malformed)
            defer { fixture.remove() }
            let document = fixture.document()
            let before = try XCTUnwrap(fixture.original[fixture.first])
            XCTAssertNil(before.savedLight(x: fixture.emitter.x, y: fixture.emitter.y, z: fixture.emitter.z))
            _ = try await document.edit([try await fixture.metadataEdit(document)], label: "Inventory", id: UUID())
            _ = try await document.save()
            try fixture.capture("after-save")
            let reopened = fixture.document()
            let loaded = try await reopened.column(fixture.first)
            let after = try XCTUnwrap(loaded)
            XCTAssertNil(after.savedLight(x: fixture.emitter.x, y: fixture.emitter.y, z: fixture.emitter.z))
            XCTAssertEqual(try fixture.root(fixture.first)["isLightOn"], flag.map(NBT.byte))
            XCTAssertTrue(try fixture.root(fixture.first)["sections"] == fixture.roots[fixture.first]?["sections"])
        }
    }
}

private struct SaveLightFixture {
    let first = ColumnAddress(x: -1, z: 0), second = ColumnAddress(x: 0, z: 0), far = ColumnAddress(x: 1, z: 0)
    let emitter = BlockPosition(x: -1, y: 2, z: 8), container = BlockPosition(x: -2, y: 1, z: 8)
    let world: URL
    let output: URL
    let roots: [ColumnAddress: NBT]
    let original: [ColumnAddress: ChunkColumn]
    let neighborPayload: Data
    let farPayload: Data
    var addresses: [ColumnAddress] { [first, second, far] }

    init(name: String, version: Int = 3955, lightFlag: Int8? = 1, malformed: Bool = false) throws {
        world = try makeTestWorld()
        output = try TestResources.repositoryURL(
            "build/investigations/2026-10-28-save-light-compatibility/snapshots-\(ProcessInfo.processInfo.processIdentifier)/\(name)")
        let palette: [BlockState] = [
            .air, .init(name: "minecraft:stone", properties: [:]),
            .init(name: "minecraft:chest", properties: [:]), .init(name: "minecraft:glowstone", properties: [:]),
        ]
        var values: [ColumnAddress: NBT] = [:]
        for address in [ColumnAddress(x: -1, z: 0), .init(x: 0, z: 0), .init(x: 1, z: 0)] {
            var cells = [UInt16](repeating: 0, count: 4096)
            for z in 0..<16 { for x in 0..<16 { cells[x + z * 16] = 1 } }
            let hasSource = address.x == -1
            if hasSource {
                cells[15 + 8 * 16 + 2 * 256] = 3
                cells[14 + 8 * 16 + 256] = 2
            }
            let page = SectionPage(y: 0, palette: palette, indices: cells)
            var block = Data(count: 2048)
            var sky = Data(count: 2048)
            for y in 0..<16 {
                for z in 0..<16 {
                    for x in 0..<16 {
                        let index = x + z * 16 + y * 256
                        let shift = (index & 1) * 4
                        let level = max(0, 15 - abs(address.x * 16 + x + 1) - abs(y - 2) - abs(z - 8))
                        block[index >> 1] |= UInt8(level) << shift
                        sky[index >> 1] |= UInt8(y == 0 ? 0 : 15) << shift
                    }
                }
            }
            var heights = [UInt64](repeating: 0, count: 37)
            for index in 0..<256 {
                let height = hasSource && index == 15 + 8 * 16 ? 3 : hasSource && index == 14 + 8 * 16 ? 2 : 1
                heights[index / 7] |= UInt64(height + 64) << (index % 7 * 9)
            }
            let objects: [NBT] =
                hasSource
                ? [
                    .compound([
                        "id": .string("minecraft:chest"), "x": .int(-2), "y": .int(1), "z": .int(8),
                        "Items": .list(type: 10, []), "CustomName": .string("{\"text\":\"Original\"}"), "test:container": SaveWorldFixture.typed,
                    ])
                ] : []
            var fields = NBTCompound([
                "DataVersion": .int(Int32(version)), "Status": .string("minecraft:full"),
                "xPos": .int(Int32(address.x)), "zPos": .int(0), "yPos": .int(-4),
                "Heightmaps": .compound(["MOTION_BLOCKING": .longs(heights)]), "test:foreign": SaveWorldFixture.typed,
                "block_entities": .list(type: 10, objects),
                "sections": .list(
                    type: 10,
                    [
                        .compound([
                            "Y": .byte(0),
                            "block_states": AnvilWriter.blockStates(page), "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                            "SkyLight": .bytes(sky), "BlockLight": .bytes(malformed ? Data([1, 2, 3]) : block), "test:section": SaveWorldFixture.typed,
                        ])
                    ]),
            ])
            fields["isLightOn"] = lightFlag.map(NBT.byte)
            values[address] = .compound(fields)
        }
        roots = values
        try AnvilWriter.write(try values.mapValues { try NBTWriter.encode($0) }, to: world.appendingPathComponent("region"))
        let reader = AnvilReader(world: world)
        original = try Dictionary(uniqueKeysWithValues: values.keys.map { address in (address, try XCTUnwrap(reader.read(address))) })
        neighborPayload = try AnvilReader.payload(XCTUnwrap(reader.source(.init(x: 0, z: 0))))
        farPayload = try AnvilReader.payload(XCTUnwrap(reader.source(.init(x: 1, z: 0))))
        try capture("before")
    }

    func document() -> WorldDocument {
        let backing = DocumentPersistence.world(world)
        return WorldDocument(world: world, persistence: backing) { try backing.source($0) }
    }

    func metadataEdit(_ document: WorldDocument) async throws -> RegionEdit {
        let selection = BlockSelection(container, container)
        let copied = try await document.copy(selection, id: UUID())
        let object = try XCTUnwrap(copied.objects.first)
        var fields = try SaveWorldFixture.fields(object.data)
        fields["CustomName"] = .string("{\"text\":\"Changed\"}")
        fields["Items"] = .list(
            type: 10,
            [
                .compound([
                    "Slot": .byte(0), "id": .string("minecraft:diamond"),
                    copied.dataVersion >= 3837 ? "count" : "Count": copied.dataVersion >= 3837 ? .int(7) : .byte(7),
                ])
            ])
        let value = BlockClipboard(
            dataVersion: copied.dataVersion, size: copied.size, palette: copied.palette, indices: copied.indices,
            objects: [BlockEntity(position: object.position, data: .compound(fields))])
        return RegionEdit(selection: selection, pasting: value)
    }

    func assertCompatible(_ document: WorldDocument, file: StaticString = #filePath, line: UInt = #line) async throws {
        for address in addresses {
            let column = try await document.column(address)
            XCTAssertTrue(column?.light == original[address]?.light, "Compatible saved light was discarded", file: file, line: line)
            XCTAssertTrue(column?.motionBlocking == original[address]?.motionBlocking, "Compatible heightmap was discarded", file: file, line: line)
        }
    }

    func payload(_ address: ColumnAddress) throws -> Data { try AnvilReader.payload(XCTUnwrap(AnvilReader(world: world).source(address))) }
    func root(_ address: ColumnAddress) throws -> NBT {
        var reader = NBTReader(try payload(address))
        return try reader.read()
    }
    func files() throws -> [String: Data] {
        let directory = world.appendingPathComponent("region")
        return try Dictionary(
            uniqueKeysWithValues: FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "mca" }.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    func capture(_ stage: String) throws {
        let target = output.appendingPathComponent(stage).appendingPathComponent("region")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for (name, data) in try files() { try data.write(to: target.appendingPathComponent(name)) }
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
