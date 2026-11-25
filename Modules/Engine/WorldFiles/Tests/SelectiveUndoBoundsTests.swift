import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class SelectiveUndoBoundsTests: XCTestCase {
    func testOutsideContainerRefusesBeforeAndAfterSavingTheSmallerFrameInEveryFormat() async throws {
        for format in ["nbt", "schem", "litematic"] {
            for saveFirst in [false, true] {
                let fixture = try UndoBoundsFixture(format: format)
                defer { fixture.remove() }
                let erased = try await fixture.erase()
                try await fixture.resize(fixture.kept)
                if saveFirst { _ = try await fixture.document.save() }
                try await refused(fixture, action: erased)
                _ = try await fixture.document.save()
                let saved = try StructureSource(file: fixture.file)
                XCTAssertEqual(saved.clipboard.size, SIMD3(2, 1, 1))
                XCTAssertTrue(saved.clipboard.objects.isEmpty)
                let column = try await fixture.document.column(fixture.point.column)
                XCTAssertNil(column?.blockEntities.first { $0.position == fixture.point })
            }
        }
    }

    func testRestoredEntityTreeCannotEscapeTheFrame() async throws {
        for format in ["nbt", "schem", "litematic"] {
            for saveFirst in [false, true] {
                let fixture = try UndoBoundsFixture(format: format, entity: true)
                defer { fixture.remove() }
                let removed = try await fixture.erase()
                try await fixture.resize(fixture.kept)
                if saveFirst { _ = try await fixture.document.save() }
                try await refused(fixture, action: removed)
                _ = try await fixture.document.save()
                XCTAssertTrue(try StructureSource(file: fixture.file).clipboard.entities?.isEmpty != false)
            }
        }
    }

    func testBoundsDependencyIncludesEveryFaceAndShiftedLowerEdges() async throws {
        for axis in 0..<3 {
            for lowerEdge in [false, true] {
                var point = SIMD3(repeating: lowerEdge ? 2 : 1)
                point[axis] = lowerEdge ? 0 : 3
                var low = SIMD3(repeating: 0)
                var high = SIMD3(repeating: 3)
                if lowerEdge { low[axis] = 2 } else { high[axis] = 1 }
                let kept = BlockSelection(.init(x: low.x, y: low.y, z: low.z), .init(x: high.x, y: high.y, z: high.z))
                let anchor = BlockPosition(x: lowerEdge ? 3 : 0, y: lowerEdge ? 3 : 0, z: lowerEdge ? 3 : 0)
                let fixture = try UndoBoundsFixture(
                    format: "nbt", size: SIMD3(repeating: 4), point: .init(x: point.x, y: point.y, z: point.z), anchor: anchor, kept: kept)
                defer { fixture.remove() }
                let removed = try await fixture.erase()
                try await fixture.resize(kept)
                try await refused(fixture, action: removed)
            }
        }
    }

    func testMixedInverseRefusesAtomicallyBeforeRestoringItsKeptCells() async throws {
        let fixture = try UndoBoundsFixture(format: "nbt", entity: true)
        defer { fixture.remove() }
        _ = try await fixture.document.edit(
            [
                RegionEdit(selection: BlockSelection(.zero, .zero), state: .air),
                RegionEdit(
                    selection: BlockSelection(fixture.point, fixture.point), patchingEntities: EntityPatch(before: [fixture.payload], after: [], scoped: true)),
            ], label: "Remove block and entity", id: UUID())
        let history = await fixture.document.history()
        let action = try XCTUnwrap(history.entries.last?.commandID)
        try await fixture.resize(fixture.kept)
        try await refused(fixture, action: action)
        let column = try await fixture.document.column(.init(x: 0, z: 0))
        XCTAssertTrue(column?.sections[0]?.state(0, 0, 0).isAir == true)
        XCTAssertEqual(column?.entities, [])
    }

    func testInsideChangesRemainReversibleEvenWhenTheOriginalSelectionCrossesTheNewFrame() async throws {
        for format in ["nbt", "schem", "litematic"] {
            for saveFirst in [false, true] {
                for entity in [false, true] {
                    let fixture = try UndoBoundsFixture(format: format, entity: entity, point: .init(x: 1, y: 0, z: 0))
                    defer { fixture.remove() }
                    let erased = try await fixture.erase(selection: fixture.original)
                    try await fixture.resize(fixture.kept)
                    if saveFirst { _ = try await fixture.document.save() }
                    let revision = await fixture.document.revision
                    _ = try await fixture.document.undoOnly(erased, revision: revision, id: UUID())
                    try await fixture.assertSaved(size: SIMD3(2, 1, 1), present: true)
                    _ = try await fixture.document.undo(id: UUID())
                    try await fixture.assertSaved(size: SIMD3(2, 1, 1), present: false)
                    _ = try await fixture.document.redo(id: UUID())
                    try await fixture.assertSaved(size: SIMD3(2, 1, 1), present: true)
                }
            }
        }
    }

    func testIndependentGrowthKeepsSelectiveUndoAndCompensationUndoRedoAvailable() async throws {
        for entity in [false, true] {
            let fixture = try UndoBoundsFixture(format: "nbt", entity: entity)
            defer { fixture.remove() }
            let erased = try await fixture.erase()
            let grown = BlockSelection(.init(x: -1, y: 0, z: 0), .init(x: 5, y: 0, z: 0))
            _ = try await fixture.document.growStructure(to: grown, id: UUID())
            _ = try await fixture.document.save()
            let revision = await fixture.document.revision
            _ = try await fixture.document.undoOnly(erased, revision: revision, id: UUID())
            try await fixture.assertSaved(size: SIMD3(7, 1, 1), present: true)
            _ = try await fixture.document.undo(id: UUID())
            try await fixture.assertSaved(size: SIMD3(7, 1, 1), present: false)
            _ = try await fixture.document.redo(id: UUID())
            try await fixture.assertSaved(size: SIMD3(7, 1, 1), present: true)
        }
    }

    func testGrowAfterDependentShrinkDoesNotEraseTheHistoryDependency() async throws {
        for entity in [false, true] {
            let fixture = try UndoBoundsFixture(format: "nbt", entity: entity)
            defer { fixture.remove() }
            let erased = try await fixture.erase()
            try await fixture.resize(fixture.kept)
            _ = try await fixture.document.growStructure(to: fixture.original, id: UUID())
            try await refused(fixture, action: erased)
        }
    }

    func testOrdinaryUndoStillRestoresBoundsAndTypedContentsAfterSave() async throws {
        for format in ["nbt", "schem", "litematic"] {
            for entity in [false, true] {
                let fixture = try UndoBoundsFixture(format: format, entity: entity)
                defer { fixture.remove() }
                _ = try await fixture.erase()
                try await fixture.resize(fixture.kept)
                _ = try await fixture.document.save()
                _ = try await fixture.document.undo(id: UUID())
                _ = try await fixture.document.undo(id: UUID())
                try await fixture.assertSaved(size: SIMD3(4, 1, 1), present: true)
            }
        }
    }

    func testUndoingTheDependentResizeFirstAllowsTheOriginalSelectiveUndo() async throws {
        for format in ["nbt", "schem", "litematic"] {
            let fixture = try UndoBoundsFixture(format: format)
            defer { fixture.remove() }
            let erased = try await fixture.erase()
            try await fixture.resize(fixture.kept)
            _ = try await fixture.document.save()
            _ = try await fixture.document.undo(id: UUID())
            let revision = await fixture.document.revision
            _ = try await fixture.document.undoOnly(erased, revision: revision, id: UUID())
            try await fixture.assertSaved(size: SIMD3(4, 1, 1), present: true)
        }
    }

    private func refused(_ fixture: UndoBoundsFixture, action: UUID) async throws {
        let before = await fixture.document.snapshot()
        let history = await fixture.document.history()
        let bounds = await fixture.document.bounds
        let status = await fixture.document.status()
        let bytes = try Data(contentsOf: fixture.file)
        do {
            _ = try await fixture.document.undoOnly(action, revision: before.revision, id: UUID())
            XCTFail("A later bound change depends on the erased contents")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Cannot undo only this action"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("structure bounds"), error.localizedDescription)
        }
        let after = await fixture.document.snapshot()
        let afterHistory = await fixture.document.history()
        let afterBounds = await fixture.document.bounds
        let afterStatus = await fixture.document.status()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(afterBounds, bounds)
        XCTAssertEqual(afterStatus.isDirty, status.isDirty)
        XCTAssertFalse(afterStatus.busy)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
    }
}

private struct UndoBoundsFixture {
    let folder: URL
    let file: URL
    let point: BlockPosition
    let original: BlockSelection
    let kept: BlockSelection
    let payload: NBT
    let entity: Bool
    let document: WorldDocument

    init(
        format: String, entity: Bool = false, size: SIMD3<Int> = SIMD3(4, 1, 1), point: BlockPosition = .init(x: 3, y: 0, z: 0),
        anchor: BlockPosition = .zero, kept: BlockSelection = BlockSelection(.zero, .init(x: 1, y: 0, z: 0))
    ) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-history-bounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("source." + format)
        self.point = point
        self.kept = kept
        self.entity = entity
        original = BlockSelection(.zero, .init(x: size.x - 1, y: size.y - 1, z: size.z - 1))
        let stack = NBT.compound([
            "Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64),
            "foreign": .long(9_007_199_254_740_993), "empty": .list(type: 4, []),
        ])
        let common: [String: NBT] = ["Items": .list(type: 10, [stack]), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]
        var fields = NBTCompound(common)
        fields["id"] = .string(entity ? "minecraft:chest_minecart" : "minecraft:chest")
        if entity {
            fields["UUID"] = .ints([0, 0, 0, 42])
            fields["Pos"] = .list(type: 6, [.double(Double(point.x) + 0.25), .double(Double(point.y) + 0.25), .double(Double(point.z) + 0.25)])
            fields["Passengers"] = .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 43]),
                        "Pos": .list(type: 6, [.double(Double(point.x) + 0.5), .double(Double(point.y) + 0.5), .double(Double(point.z) + 0.5)]),
                        "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                    ])
                ])
        }
        payload = .compound(fields)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        indices[(anchor.y * size.z + anchor.z) * size.x + anchor.x] = 2
        if !entity { indices[(point.y * size.z + point.z) * size.x + point.x] = 1 }
        let value = BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [.air, try BlockCatalog.resolve("chest[facing=north,type=single,waterlogged=false]"), try BlockCatalog.resolve("stone")], indices: indices,
            objects: entity ? [] : [BlockEntity(position: point, data: payload).moved(to: point)], entities: entity ? [payload] : nil)
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let reader = UndoBoundsReader(backing)
        document = WorldDocument(
            world: file, bounds: source.bounds, persistence: backing, sourcesChanged: { backing, _ in await reader.update(backing) },
            read: { try await reader.source($0) })
    }

    func erase(selection: BlockSelection? = nil) async throws -> UUID {
        if entity {
            _ = try await document.edit(
                [RegionEdit(selection: selection ?? BlockSelection(point, point), patchingEntities: EntityPatch(before: [payload], after: [], scoped: true))],
                label: "Remove entity", id: UUID())
        } else {
            _ = try await document.fill(selection ?? BlockSelection(point, point), with: .air, id: UUID())
        }
        let history = await document.history()
        return try XCTUnwrap(history.entries.last?.commandID)
    }

    func resize(_ bounds: BlockSelection) async throws {
        let revision = await document.revision
        _ = try await document.resizeStructure(to: bounds, revision: revision, trimming: false, id: UUID())
    }

    func assertSaved(size: SIMD3<Int>, present: Bool, file location: StaticString = #filePath, line: UInt = #line) async throws {
        _ = try await document.save()
        let saved = try StructureSource(file: file)
        XCTAssertEqual(saved.clipboard.size, size, file: location, line: line)
        let restored = entity ? saved.clipboard.entities?.first : saved.clipboard.objects.first?.data
        if present {
            let data = try XCTUnwrap(restored, file: location, line: line)
            XCTAssertEqual(data["Items"]?.items.first, payload["Items"]?.items.first, file: location, line: line)
            XCTAssertEqual(data["Foreign"], payload["Foreign"], file: location, line: line)
            XCTAssertEqual(data["Empty"], payload["Empty"], file: location, line: line)
            if entity {
                XCTAssertEqual(data["UUID"], payload["UUID"], file: location, line: line)
                XCTAssertEqual(data["Passengers"]?.items.first?["Foreign"], payload["Passengers"]?.items.first?["Foreign"], file: location, line: line)
                XCTAssertEqual(data["Passengers"]?.items.first?["Empty"], payload["Passengers"]?.items.first?["Empty"], file: location, line: line)
            }
        } else {
            XCTAssertNil(restored, file: location, line: line)
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty, file: location, line: line)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

private actor UndoBoundsReader {
    private var backing: any DocumentBacking
    init(_ backing: any DocumentBacking) { self.backing = backing }
    func update(_ backing: any DocumentBacking) { self.backing = backing }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
}
