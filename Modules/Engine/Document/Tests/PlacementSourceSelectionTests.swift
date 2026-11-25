import Document
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class PlacementSourceSelectionTests: XCTestCase {
    func testEverySourceShapeKeepsUnselectedBlocksAndTypedObjectsAndEntitiesThroughUndoRedo() async throws {
        for shape in SelectionShape.allCases {
            try await check(shape: shape, thickness: 2)
        }
    }

    func testShapeIntersectsTheExplicitMaskAndAnEmptySourceCannotDeleteItsBounds() async throws {
        for contents in [(true, true), (true, false), (false, true)] {
            try await check(shape: .ellipsoid, thickness: 1, sparse: true, blocks: contents.0, creatures: contents.1)
            try await check(shape: .interior, thickness: 3, blocks: contents.0, creatures: contents.1)
        }
    }

    private func check(shape: SelectionShape, thickness: Int, sparse: Bool = false, blocks: Bool = true, creatures: Bool = true) async throws {
        let origin = BlockPosition(x: -18, y: 5, z: 14)
        let target = origin + SIMD3(32, 0, 0)
        let positions = (0..<125).map { BlockPosition(x: $0 % 5, y: $0 / 25, z: $0 / 5 % 5) }
        let objects = [positions[0], positions[62]].map { point in
            BlockEntity(
                position: point,
                data: .compound([
                    "id": .string("minecraft:barrel"), "Items": .list(type: 10, []),
                    "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 8, []),
                ])
            ).moved(to: point)
        }
        var indices = [UInt32](repeating: 0, count: 125)
        for object in objects { indices[object.position.x + object.position.z * 5 + object.position.y * 25] = 1 }
        let entities = [positions[0], positions[62]].enumerated().map { index, point in
            NBT.compound([
                "id": .string("minecraft:marker"), "UUID": .ints([0, 0, 0, Int32(index + 1)]), "Foreign": .long(9_007_199_254_740_993),
                "Tag": .string(String(index)), "Empty": .list(type: 8, []),
                "Pos": .list(type: 6, [.double(Double(point.x) + 0.5), .double(Double(point.y)), .double(Double(point.z) + 0.5)]),
            ])
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 5),
            palette: [.init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:barrel", properties: ["facing": "up", "open": "false"])],
            indices: indices, objects: objects, entities: entities)
        let columns = try ClipboardColumns.build(value, at: origin)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/shaped-move-" + UUID().uuidString)) { address in
            DocumentSource(
                column: columns[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let bounds = value.selection(at: origin)
        let mask: Set<BlockPosition>? = sparse ? [origin, origin + SIMD3(2, 2, 2)] : nil
        let request = SelectionRequest(selection: bounds, shape: shape, cells: mask, thickness: thickness)
        let baseline = try await document.readSelection(bounds)
        let captured = try await document.readSelection(request)
        let before = await document.snapshot()
        let selected = Set(
            positions.filter { point in
                let world = origin + SIMD3(point.x, point.y, point.z)
                return shape.contains(world, in: bounds, thickness: thickness) && mask?.contains(world) != false
            })
        let plan = PlacementPlan(clipboard: captured.value, origin: target, source: captured, blocks: blocks, creatures: creatures)
        let change = try await document.edit(plan.edits(), label: "Shaped move", id: UUID())
        let source = try await document.readSelection(bounds)
        let destination = try await document.readSelection(value.selection(at: target))
        for point in positions {
            XCTAssertEqual(source.state(point), blocks && selected.contains(point) ? .air : baseline.state(point), "\(shape), \(point)")
            XCTAssertEqual(destination.state(point), blocks ? captured.value.state(point) ?? .air : .air, "\(shape), \(point)")
        }
        XCTAssertEqual(byPosition(source.objects), byPosition(baseline.objects.filter { !blocks || !selected.contains($0.position) }))
        XCTAssertEqual(byPosition(destination.objects), byPosition(blocks ? captured.value.objects : []))
        let remaining = try (baseline.entities ?? []).filter { node in
            if !creatures { return true }
            return !selected.contains(try EntityTree.block(node))
        }
        XCTAssertEqual(byTag(source.entities), byTag(remaining))
        XCTAssertEqual(byTag(destination.entities), byTag(creatures ? captured.value.entities : nil))
        let after = await document.snapshot()
        let history = await document.history()
        if selected.isEmpty {
            XCTAssertNil(change.commandID)
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertTrue(history.entries.isEmpty)
        } else {
            XCTAssertEqual(history.entries.count, 1)
            _ = try await document.undo(id: UUID())
            let undone = await document.snapshot()
            XCTAssertEqual(undone.stateDigest, before.stateDigest)
            _ = try await document.redo(id: UUID())
            let redone = await document.snapshot()
            XCTAssertEqual(redone.stateDigest, after.stateDigest)
        }
    }

    private func byTag(_ entities: [NBT]?) -> [String: NBT] {
        Dictionary(uniqueKeysWithValues: (entities ?? []).map { ($0["Tag"]?.text ?? "", $0) })
    }

    private func byPosition(_ objects: [BlockEntity]) -> [BlockPosition: NBT] {
        Dictionary(uniqueKeysWithValues: objects.map { ($0.position, $0.data) })
    }
}
