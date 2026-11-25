import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class LitematicGrowthHistoryTests: XCTestCase {
    func testSavedExplicitAndAutomaticGrowthCanBeUndoneRestoredAndRedoneOnEveryAxis() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for negative in [false, true] {
            for automatic in [false, true] {
                for axis in 0..<3 {
                    for direction in [-1, 1] {
                        let file = folder.appendingPathComponent("\(negative)-\(automatic)-\(axis)-\(direction).litematic")
                        var step = "create"
                        do {
                            let original = try fixture(negative: negative)
                            try StructureFormat.writeRoot(original, to: file)
                            let source = try StructureSource(file: file)
                            let document = document(source)
                            var low = SIMD3<Int>.zero
                            var high = SIMD3<Int>(repeating: 1)
                            if direction < 0 { low[axis] = -2 } else { high[axis] = 3 }
                            let extent = BlockSelection(.zero + low, .zero + high)
                            let point = direction < 0 ? extent.lower : extent.upper
                            step = "apply"
                            if automatic {
                                let edit = try RegionEdit(selection: BlockSelection(point, point), state: BlockCatalog.resolve("gold_block"))
                                    .expandingStructure()
                                _ = try await document.edit([edit], label: "Place outside", id: UUID())
                            } else {
                                _ = try await document.growStructure(to: extent, id: UUID())
                            }
                            for phase in 0..<5 {
                                step = "phase \(phase) history"
                                if phase == 1 { _ = try await document.undo(id: UUID()) }
                                if phase == 2 { _ = try await document.redo(id: UUID()) }
                                if phase == 3 { _ = try await document.travel(to: 0, id: UUID()) }
                                if phase == 4 { _ = try await document.travel(to: 1, id: UUID()) }
                                let grown = phase != 1 && phase != 3
                                let expected = grown ? extent : source.bounds
                                let bounds = await document.bounds
                                XCTAssertEqual(bounds, expected)
                                step = "phase \(phase) save"
                                _ = try await document.save()
                                let saved = try StructureSource(file: file)
                                XCTAssertEqual(saved.bounds, expected)
                                let shift = source.bounds.lower - saved.bounds.lower
                                for y in 0..<2 {
                                    for z in 0..<2 {
                                        for x in 0..<2 {
                                            let p = BlockPosition(x: x, y: y, z: z)
                                            XCTAssertEqual(saved.clipboard.state(p + shift), source.clipboard.state(p))
                                        }
                                    }
                                }
                                XCTAssertEqual(
                                    try saved.clipboard.objects.map { try $0.translated(by: saved.bounds.lower, dataVersion: 3955) }, source.clipboard.objects)
                                let roots = try EntityTree.translated(
                                    saved.clipboard.entities ?? [], by: saved.bounds.lower.vector, dataVersion: 3955)
                                XCTAssertEqual(
                                    try XCTUnwrap(EntityIdentity.indexed(roots)), try XCTUnwrap(EntityIdentity.indexed(source.clipboard.entities ?? [])))
                                XCTAssertEqual(saved.root["ForeignRoot"], original["ForeignRoot"])
                                let region = try XCTUnwrap(saved.root["Regions"]?["Selection"])
                                XCTAssertEqual(region["ForeignRegion"], original["Regions"]?["Selection"]?["ForeignRegion"])
                                XCTAssertEqual(region["PendingBlockTicks"], ticks(shift: SIMD3(shift.x, shift.y, shift.z), fluid: false))
                                XCTAssertEqual(region["PendingFluidTicks"], ticks(shift: SIMD3(shift.x, shift.y, shift.z), fluid: true))
                                for entry in original["Regions"]?["Selection"]?["BlockStatePalette"]?.items ?? [] {
                                    let after = try XCTUnwrap(region["BlockStatePalette"]?.items.first { $0["Name"] == entry["Name"] })
                                    XCTAssertEqual(after["ForeignPalette"], entry["ForeignPalette"])
                                }
                                if !grown {
                                    XCTAssertEqual(region["Position"], original["Regions"]?["Selection"]?["Position"])
                                    XCTAssertEqual(region["Size"], original["Regions"]?["Selection"]?["Size"])
                                } else if automatic {
                                    XCTAssertEqual(saved.clipboard.state(point - saved.bounds.lower)?.name, "minecraft:gold_block")
                                }
                                let status = await document.status()
                                let history = await document.history()
                                XCTAssertFalse(status.isDirty)
                                XCTAssertEqual(history.entries.count, 1)
                                XCTAssertEqual(history.cursor, grown ? 1 : 0)
                            }
                        } catch {
                            XCTFail("\(file.lastPathComponent), \(step): \(String(reflecting: error))")
                            return
                        }
                    }
                }
            }
        }
    }

    func testNamedRegionUndoAfterSaveKeepsTheUnselectedRegionUntouched() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("named.litematic")
        guard case .compound(var root) = try fixture(negative: true), case .compound(var regions)? = root["Regions"] else {
            throw WorldError.invalid("Invalid named fixture")
        }
        let neighbor = try neighbor()
        regions["Neighbor"] = neighbor
        root["Regions"] = .compound(regions)
        try StructureFormat.writeRoot(.compound(root), to: file)
        let source = try StructureSource(file: file, region: "Selection")
        let document = document(source)
        let extent = BlockSelection(.init(x: -2, y: -1, z: -3), .init(x: 3, y: 1, z: 1))
        _ = try await document.growStructure(to: extent, id: UUID())
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: file, region: "Selection")
            XCTAssertEqual(saved.bounds, phase == 1 ? source.bounds : extent)
            XCTAssertEqual(saved.root["Regions"]?["Neighbor"], neighbor)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    func testMultipleRegionsCanSaveUndoOfGrowthAndAnEditInsideTheOriginalGap() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("regions.litematic")
        guard case .compound(var root) = try fixture(negative: true), case .compound(var regions)? = root["Regions"] else {
            throw WorldError.invalid("Invalid multi-region fixture")
        }
        let neighbor = try neighbor()
        regions["Neighbor"] = neighbor
        root["Regions"] = .compound(regions)
        try StructureFormat.writeRoot(.compound(root), to: file)
        let source = try StructureSource(file: file)
        let document = document(source)
        let extent = BlockSelection(.init(x: -2, y: 0, z: 0), .init(x: source.bounds.upper.x + 2, y: 1, z: 1))
        _ = try await document.growStructure(to: extent, id: UUID())
        let point = BlockPosition(x: 2, y: 0, z: 0)
        for phase in 0..<6 {
            if phase == 1 { _ = try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve("glass"), id: UUID()) }
            if phase == 2 || phase == 3 { _ = try await document.undo(id: UUID()) }
            if phase == 4 || phase == 5 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: file)
            XCTAssertEqual(saved.bounds, phase == 3 ? source.bounds : extent)
            for name in ["Selection", "Neighbor"] {
                for key in ["Position", "Size", "ForeignRegion", "PendingBlockTicks", "PendingFluidTicks"] {
                    XCTAssertEqual(saved.root["Regions"]?[name]?[key], root["Regions"]?[name]?[key])
                }
            }
            let local = point - saved.bounds.lower
            XCTAssertEqual(saved.clipboard.state(local)?.name, phase == 1 || phase == 5 ? "minecraft:glass" : nil)
            if phase == 3 { XCTAssertEqual(try LitematicFormat.regions(saved.root).count, 2) }
            let roots = try EntityTree.translated(saved.clipboard.entities ?? [], by: saved.bounds.lower.vector, dataVersion: 3955)
            XCTAssertEqual(try XCTUnwrap(EntityIdentity.indexed(roots)), try XCTUnwrap(EntityIdentity.indexed(source.clipboard.entities ?? [])))
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func neighbor() throws -> NBT {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 2), palette: [.air], indices: Array(repeating: 0, count: 8), objects: [])
        guard case .compound(var region)? = try LitematicFormat.root(value)["Regions"]?["Selection"] else {
            throw WorldError.invalid("Invalid neighbor fixture")
        }
        region["Position"] = .compound(["x": .int(12), "y": .int(19), "z": .int(-5)])
        region["ForeignRegion"] = .long(9_007_199_254_740_993)
        return .compound(region)
    }

    private func document(_ source: StructureSource) -> WorldDocument {
        let reader = GrowthStructureReader(source)
        return WorldDocument(
            world: source.file, bounds: source.bounds, persistence: DocumentPersistence.structure(source),
            sourcesChanged: { backing, _ in await reader.update(backing) }
        ) { try await reader.read($0) }
    }

    private func fixture(negative: Bool) throws -> NBT {
        let child: NBT = .compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, 2]),
            "Pos": .list(type: 6, [.double(0.5), .double(3.75), .double(0.5)]), "Empty": .list(type: 4, []),
        ])
        let entity: NBT = .compound([
            "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(-0.25), .double(3), .double(0.5)]),
            "Passengers": .list(type: 10, [child]), "Foreign": .long(9_007_199_254_740_993),
        ])
        let external: NBT = .compound([
            "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, 3]),
            "Pos": .list(type: 6, [.double(17.5), .double(-1.25), .double(0.5)]), "Empty": .list(type: 4, []),
        ])
        let object = BlockEntity(
            position: .zero,
            data: .compound([
                "id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0), "Items": .list(type: 10, []),
                "Foreign": .compound(["large": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])]),
            ]))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 2), palette: [try BlockCatalog.resolve("chest"), try BlockCatalog.resolve("stone")],
            indices: [0] + Array(repeating: 1, count: 7), objects: [object], entities: [entity, external])
        guard case .compound(var root) = try LitematicFormat.root(value), case .compound(var region)? = root["Regions"]?["Selection"] else {
            throw WorldError.invalid("Invalid growth fixture")
        }
        region["Position"] = .compound(["x": .int(9), "y": .int(20), "z": .int(-4)])
        region["Size"] = .compound(["x": .int(negative ? -2 : 2), "y": .int(negative ? -2 : 2), "z": .int(negative ? -2 : 2)])
        region["PendingBlockTicks"] = ticks(shift: .zero, fluid: false)
        region["PendingFluidTicks"] = ticks(shift: .zero, fluid: true)
        region["ForeignRegion"] = .compound(["empty": .list(type: 4, []), "value": .long(9_007_199_254_740_993)])
        region["BlockStatePalette"] = .list(
            type: 10,
            try (region["BlockStatePalette"]?.items ?? []).map { entry in
                guard case .compound(var fields) = entry else { throw WorldError.invalid("Invalid fixture palette") }
                fields["ForeignPalette"] = .list(type: 4, [])
                return .compound(fields)
            })
        root["Regions"] = .compound(["Selection": .compound(region)])
        root["ForeignRoot"] = .compound(["empty": .list(type: 4, []), "value": .long(9_007_199_254_740_993)])
        return .compound(root)
    }

    private func ticks(shift: SIMD3<Int>, fluid: Bool) -> NBT {
        let coordinates: [String: NBT] =
            fluid
            ? ["x": .float(Float(shift.x)), "y": .double(Double(shift.y)), "z": .int(Int32(1 + shift.z))]
            : ["x": .long(Int64(shift.x)), "y": .short(Int16(1 + shift.y)), "z": .byte(Int8(shift.z))]
        return .list(type: 10, [.compound(NBTCompound(coordinates.merging(["Empty": .list(type: 4, [])]) { a, _ in a }))])
    }
}

private actor GrowthStructureReader {
    private var source: StructureSource

    init(_ source: StructureSource) { self.source = source }

    func read(_ address: ColumnAddress) throws -> DocumentSource? {
        source.columns[address] == nil ? nil : try DocumentPersistence.structure(source).source(address)
    }

    func update(_ backing: any DocumentBacking) {
        if case .structure(let source)? = backing as? DocumentPersistence { self.source = source }
    }
}
