import Document
import Formats
import Synchronization
import Voxel
import WorldModel
import XCTest

final class EntityRegionReplacementTests: XCTestCase {
    private let selection = BlockSelection(.init(x: 4, y: 0, z: 0), .init(x: 27, y: 1, z: 1))

    func testMaskedAndShapedGroupsPreserveEntitiesOutsideTheirDisplayedScope() async throws {
        let bounds = BlockSelection(.zero, .init(x: 4, y: 4, z: 4))
        let points = [BlockPosition(x: 2, y: 2, z: 2), .init(x: 1, y: 2, z: 2), .zero]
        let roots = points.enumerated().map { index, point in
            NBT.compound([
                "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, Int32(index + 1)]), "Health": .float(10),
                "Pos": .list(type: 6, [.double(Double(point.x)), .double(Double(point.y)), .double(Double(point.z))]),
                "Foreign": .list(type: 4, []),
            ])
        }
        let entities = try WorldEntity.read(.list(type: 10, roots), dataVersion: 3955)
        let requests = [
            SelectionRequest(selection: bounds, cells: [points[0]]),
            SelectionRequest(selection: bounds, shape: .ellipsoid),
            SelectionRequest(selection: bounds, shape: .shell, thickness: 2),
        ]
        for request in requests {
            for remove in [false, true] {
                let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/masked-entities")) { _ in
                    DocumentSource(column: column, digest: Data([1]))
                }
                let captured = try await document.readSelection(request)
                let sparse = try await document.readEntities(request)
                let selected = captured.value.entities ?? []
                XCTAssertEqual(sparse.entities, selected)
                XCTAssertEqual(sparse.dependencies, captured.dependencies)
                XCTAssertFalse(selected.isEmpty)
                XCTAssertLessThan(selected.count, roots.count)
                let changed = try selected.map { try NBTPath("Health").replacing(in: $0, with: .float(7)) }
                let text = try SNBT.encode(.compound(["Entities": .list(type: 10, changed)]))
                let edit = try EntityNBTEdit(original: sparse, request: request, text: text, baseline: nil, remove: remove)
                _ = try await document.edit(edit.proposal.validatedEdits(), label: "Masked entities", id: UUID())
                let updatedColumn = try await document.column(column.address)
                let result = try XCTUnwrap(updatedColumn).entities
                for original in entities {
                    let included = selected.contains(original.data)
                    let current = result.first { EntityIdentity($0.data) == EntityIdentity(original.data) }
                    if remove && included {
                        XCTAssertNil(current)
                    } else {
                        XCTAssertEqual(current?.data["Health"], .float(included ? 7 : 10))
                        XCTAssertEqual(current?.data["Foreign"], .list(type: 4, []))
                    }
                }
                _ = try await document.undo(id: UUID())
                let undone = try await document.column(column.address)
                XCTAssertEqual(undone?.entities, entities)
                _ = try await document.redo(id: UUID())
                let redone = try await document.column(column.address)
                XCTAssertEqual(redone?.entities, result)
            }
        }
    }

    func testEntityGroupCrossesColumnsWithoutBlockPayloadAndKeepsAnonymousRootsAndHistory() async throws {
        let document = try document()
        let original = try await columns(document)
        let captured = try await document.readSelection(SelectionRequest(selection: selection))
        let text = try movedText(captured.value)
        let edit = try EntityNBTEdit(original: captured.value, request: .init(selection: selection), text: text, baseline: nil, remove: false)
        let operations = try edit.proposal.validatedEdits()
        XCTAssertNil(operations.first?.clipboard)
        XCTAssertEqual(operations.first?.entityReplacement?.roots.count, 2)
        XCTAssertFalse(edit.proposal.erase)
        XCTAssertFalse(edit.proposal.showsRemovals)
        let prepared = try await document.prepareEdit(operations, label: "Edit entity group")
        XCTAssertTrue(prepared.edit.remeshColumns.isEmpty)
        _ = try await document.apply(prepared.edit, id: UUID())
        let result = try await columns(document)
        XCTAssertEqual(result[0].sections, original[0].sections)
        XCTAssertEqual(result[1].sections, original[1].sections)
        XCTAssertEqual(result[0].entities.map(\.position.x), [2])
        XCTAssertEqual(Set(result[1].entities.map(\.position.x)), [20, 21])
        let moved = try XCTUnwrap(result[1].entities.first { $0.position.x == 21 })
        XCTAssertEqual(moved.data["Health"], .float(7))
        XCTAssertEqual(moved.data["Foreign"], .list(type: 4, [.long(9_007_199_254_740_993)]))
        _ = try await document.undo(id: UUID())
        let undone = try await columns(document)
        XCTAssertEqual(undone[0].entities, original[0].entities)
        XCTAssertEqual(undone[1].entities, original[1].entities)
        _ = try await document.redo(id: UUID())
        let redone = try await columns(document)
        XCTAssertEqual(redone[0].entities, result[0].entities)
        XCTAssertEqual(redone[1].entities, result[1].entities)
    }

    func testAmbiguousAnonymousMoveWithTypedEmptyListsIsRefusedWithoutMutation() async throws {
        let document = try document(foreign: .list(type: 4, []))
        let original = try await columns(document)
        let captured = try await document.readSelection(SelectionRequest(selection: selection))
        let text = try movedText(captured.value)
        XCTAssertThrowsError(try EntityNBTEdit(original: captured.value, request: .init(selection: selection), text: text, baseline: nil, remove: false)) {
            XCTAssertTrue($0.localizedDescription.contains("Cannot preserve empty NBT list types"))
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let result = try await columns(document)
        XCTAssertEqual(result[0].entities, original[0].entities)
        XCTAssertEqual(result[1].entities, original[1].entities)
    }

    func testEmptyReplacementRemovesOnlyTheSelectedRegion() async throws {
        let document = try document()
        let captured = try await document.readSelection(SelectionRequest(selection: selection))
        let edit = try EntityNBTEdit(original: captured.value, request: .init(selection: selection), text: "", baseline: nil, remove: true)
        let operations = try edit.proposal.validatedEdits()
        XCTAssertNil(operations.first?.clipboard)
        XCTAssertEqual(operations.first?.entityReplacement?.roots.count, 0)
        _ = try await document.edit(operations, label: "Remove group", id: UUID())
        let result = try await columns(document)
        XCTAssertEqual(result[0].entities.map(\.position.x), [2])
        XCTAssertTrue(result[1].entities.isEmpty)
    }

    func testEntityReplacementStillChecksTheSourceDataVersion() async throws {
        let document = try document()
        let edit = RegionEdit(
            selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: 3954, roots: []))
        do {
            _ = try await document.prepareEdit([edit], label: "Wrong version")
            XCTFail("An incompatible entity replacement was prepared")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("DataVersion"))
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
    }

    func testInvalidReplacementDataAndBoundsAreRefusedBeforeReadingOrChangingTheDocument() async throws {
        let cases: [([NBT], String)] = [
            ([.compound([:])], "Invalid entity data"),
            (
                [
                    .compound([
                        "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(28), .double(0), .double(0)]),
                    ])
                ], "Entity placement extends beyond"
            ),
        ]
        for (roots, reason) in cases {
            let reads = Mutex(0)
            let document = try document(didRead: { reads.withLock { $0 += 1 } })
            let edit = RegionEdit(selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: roots))
            do {
                _ = try await document.prepareEdit([edit], label: "Invalid replacement")
                XCTFail("Invalid entity data was prepared")
            } catch { XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription) }
            XCTAssertEqual(reads.withLock { $0 }, 0)
            let status = await document.status()
            let history = await document.history()
            XCTAssertFalse(status.isDirty)
            XCTAssertTrue(history.entries.isEmpty)
        }
    }

    private func movedText(_ clipboard: BlockClipboard) throws -> String {
        var nodes = try XCTUnwrap(clipboard.entities)
        let index = try XCTUnwrap(nodes.firstIndex { $0["Pos"]?.items.first?.number == 1 })
        guard case .compound(var fields) = nodes[index] else { throw WorldError.invalid("Invalid entity fixture") }
        fields["Health"] = .float(7)
        fields["Pos"] = .list(type: 6, [.double(17), .double(0), .double(0)])
        nodes[index] = .compound(fields)
        return try SNBT.encode(.compound(["Entities": .list(type: 10, nodes)]))
    }

    private func document(
        foreign: NBT = .list(type: 4, [.long(9_007_199_254_740_993)]), didRead: @escaping @Sendable () -> Void = {}
    ) throws -> WorldDocument {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let roots = [2, 5, 20].map { x in
            NBT.compound([
                "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(Double(x)), .double(0), .double(0)]),
                "Health": .float(10), "Foreign": foreign,
            ])
        }
        let entities = try WorldEntity.read(.list(type: 10, roots))
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-replacement")) { address in
            didRead()
            let column = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0, entities: entities.filter { Int($0.position.x) / 16 == address.x })
            return DocumentSource(column: column, digest: Data([UInt8(address.x)]))
        }
    }

    private func columns(_ document: WorldDocument) async throws -> [ChunkColumn] {
        var columns: [ChunkColumn] = []
        for x in 0...1 {
            let column = try await document.column(.init(x: x, z: 0))
            columns.append(try XCTUnwrap(column))
        }
        return columns
    }
}
