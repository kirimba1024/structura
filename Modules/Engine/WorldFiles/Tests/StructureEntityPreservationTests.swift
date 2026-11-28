import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureEntityPreservationTests: XCTestCase {
    func testNativeSaveUndoAndRedoKeepExternalRootsPassengersAndTypedFields() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "schem", "litematic"] {
            let file = folder.appendingPathComponent("source." + format)
            let roots = [entity(1, x: -0.28125), entity(3, x: 17.5), entity(5, x: 0.5, y: 5.25)]
            let expected = try XCTUnwrap(EntityIdentity.indexed(roots))
            try StructureFormat.write(clipboard(roots), to: file)
            let document = try document(file)
            _ = try await document.fill(BlockSelection(.zero, .zero), with: try BlockCatalog.resolve("dirt"), id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try StructureSource(file: file)
                XCTAssertEqual(saved.clipboard.entities?.count, roots.count)
                XCTAssertEqual(try XCTUnwrap(EntityIdentity.indexed(saved.clipboard.entities ?? [])), expected)
                XCTAssertEqual(saved.clipboard.size, SIMD3(repeating: 2))
                XCTAssertEqual(saved.clipboard.state(.zero)?.name, phase == 1 ? "minecraft:stone" : "minecraft:dirt")
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
            }
        }
    }

    func testAnonymousEntityClearingUsesOnlyUnmatchedSourcesForTheListType() async throws {
        func pig(_ marker: Int64, x: Double = 0.5, type: UInt8, values: [NBT]) -> NBT {
            .compound([
                "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(x), .double(0.5), .double(0.5)]),
                "test:long": .long(marker), "test:values": .list(type: type, values),
            ])
        }
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker: Int64 = 9_007_199_254_740_993
        let different = pig(marker, type: 4, values: [.long(42)])
        let shared = pig(marker, type: 8, values: [.string("Keep this")])
        let second = pig(marker + 2, type: 8, values: [.string("Clear this")])
        let separate = pig(marker + 4, x: 1.5, type: 4, values: [.long(13)])
        let cleared = try NBTPath("test:values").replacing(in: second, with: .list(type: 8, []))
        for (first, conflict) in [(different, true), (shared, false)] {
            let file = folder.appendingPathComponent(conflict ? "conflict.nbt" : "shared.nbt")
            let initial = [first, second, separate]
            let fixture = clipboard(initial)
            try StructureFormat.write(fixture, to: file)
            let bytes = try Data(contentsOf: file)
            let document = try document(file)
            let request = SelectionRequest(selection: fixture.selection(at: .zero))
            let captured = try await document.readEntities(request)
            XCTAssertEqual(captured.entities, initial)
            let edited = [cleared, first, separate]
            let baseline = try SNBT.encode(.compound(["Entities": .list(type: 10, initial)]))
            let raw = try SNBT.encode(.compound(["Entities": .list(type: 10, edited)]))
            let prepare = { try EntityNBTEdit(original: captured, request: request, text: raw, baseline: baseline, remove: false).proposal }
            if conflict {
                XCTAssertThrowsError(try prepare()) {
                    XCTAssertTrue($0.localizedDescription.contains("ambiguous entity changes"))
                }
                let unchanged = try await document.readEntities(request)
                XCTAssertEqual(unchanged.entities, initial)
                let history = await document.history()
                XCTAssertTrue(history.entries.isEmpty)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                continue
            }
            let proposal = try prepare()
            _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try XCTUnwrap(StructureSource(file: file).clipboard.entities)
                XCTAssertEqual(saved.count, initial.count)
                XCTAssertEqual(Set(saved), Set(phase == 1 ? initial : edited))
            }
        }
    }

    func testAnonymousUnicodeReorderRefusesBeforeChangingSavedListTypes() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("entity-text.nbt")
        let labels: [(String, UInt8)] = [("Caf\u{00e9}", 4), ("Cafe\u{0301}", 8)]
        let initial = labels.map { label, type in
            NBT.compound([
                "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0.5), .double(0.5)]),
                "test:label": .string(label), "test:values": .list(type: type, []), "test:long": .long(9_007_199_254_740_993),
            ])
        }
        let fixture = clipboard(initial)
        try StructureFormat.write(fixture, to: file)
        let bytes = try Data(contentsOf: file)
        let document = try document(file)
        let request = SelectionRequest(selection: fixture.selection(at: .zero))
        let captured = try await document.readEntities(request)
        XCTAssertEqual(captured.entities, initial)
        let baseline = try SNBT.encode(.compound(["Entities": .list(type: 10, initial)]))
        let reordered = try SNBT.encode(.compound(["Entities": .list(type: 10, Array(initial.reversed()))]))
        XCTAssertFalse(baseline.utf8.elementsEqual(reordered.utf8))
        let unchanged = try EntityNBTEdit(original: captured, request: request, text: baseline, baseline: baseline, remove: false)
        XCTAssertEqual(try unchanged.proposal.validatedEdits().first?.entityReplacement?.roots, initial)
        XCTAssertThrowsError(try EntityNBTEdit(original: captured, request: request, text: reordered, baseline: baseline, remove: false)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous entity changes"))
        }
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try StructureSource(file: file).clipboard.entities, initial)
    }

    func testMultiRegionAndNamedSaveKeepExternalEntitiesInTheirOriginalRegion() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original: NBT = .compound([
            "Version": .int(6), "MinecraftDataVersion": .int(3955),
            "Regions": .compound([
                "A_right": try region(position: 32, size: 2, roots: [entity(1, x: 0.5), entity(3, x: -50.28125)]),
                "Z_left": try region(position: -17, size: -2, roots: [entity(5, x: -0.25), entity(7, x: 50.5)]),
            ]),
        ])
        for named in [nil, "A_right"] as [String?] {
            let file = folder.appendingPathComponent((named ?? "all") + ".litematic")
            try StructureFormat.writeRoot(original, to: file)
            let document = try document(file, region: named)
            _ = try await document.fill(BlockSelection(.zero, .zero), with: try BlockCatalog.resolve("dirt"), id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try StructureSource(file: file, region: named)
                XCTAssertEqual(saved.clipboard.state(.zero)?.name, phase == 1 ? "minecraft:stone" : "minecraft:dirt")
                for name in ["A_right", "Z_left"] {
                    let before = try XCTUnwrap(original["Regions"]?[name])
                    let after = try XCTUnwrap(saved.root["Regions"]?[name])
                    let expected = try XCTUnwrap(EntityIdentity.indexed(before["Entities"]?.items ?? []))
                    XCTAssertEqual(after["Entities"]?.items.count, expected.count)
                    XCTAssertEqual(try XCTUnwrap(EntityIdentity.indexed(after["Entities"]?.items ?? [])), expected)
                    for key in ["Position", "Size", "ForeignRegion"] { XCTAssertEqual(after[key], before[key]) }
                    if named != nil && name == "Z_left" { XCTAssertEqual(after, before) }
                }
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
            }
        }
    }

    private func entity(_ id: Int32, x: Double, y: Double = 1) -> NBT {
        let child: NBT = .compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, id + 1]),
            "Pos": .list(type: 6, [.double(x), .double(y + 0.75), .double(0.5)]), "Empty": .list(type: 4, []),
        ])
        return .compound([
            "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, id]),
            "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]), "Passengers": .list(type: 10, [child]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
    }

    private func clipboard(_ roots: [NBT]) -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 2), palette: [BlockState(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: 0, count: 8), objects: [], entities: roots)
    }

    private func region(position: Int32, size: Int32, roots: [NBT]) throws -> NBT {
        let root = try LitematicFormat.root(clipboard(roots))
        guard case .compound(var fields)? = root["Regions"]?["Selection"] else { throw WorldError.invalid("Missing fixture region") }
        fields["Position"] = .compound(["x": .int(position), "y": .int(0), "z": .int(0)])
        fields["Size"] = .compound(["x": .int(size), "y": .int(2), "z": .int(2)])
        fields["ForeignRegion"] = .long(9_007_199_254_740_993)
        return .compound(fields)
    }

    private func document(_ file: URL, region: String? = nil) throws -> WorldDocument {
        let source = try StructureSource(file: file, region: region)
        let backing = DocumentPersistence.structure(source)
        return WorldDocument(world: file, bounds: source.bounds, persistence: backing) { address in
            source.columns[address] == nil ? nil : try backing.source(address)
        }
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
