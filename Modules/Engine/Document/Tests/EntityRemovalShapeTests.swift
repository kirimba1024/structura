import Document
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class EntityRemovalShapeTests: XCTestCase {
    func testDeleteUsesTheSameShapeThicknessAndCellMaskForEntities() async throws {
        let bounds = BlockSelection(.zero, .init(x: 4, y: 4, z: 4))
        let points = [
            BlockPosition(x: 2, y: 2, z: 2), .zero, .init(x: 0, y: 2, z: 2),
            .init(x: 2, y: 4, z: 2), .init(x: 2, y: 1, z: 2),
        ]
        let cases: [(SelectionShape, Int, Set<BlockPosition>?, Set<Int>)] = [
            (.box, 1, nil, [0, 1, 2, 3, 4]),
            (.hollow, 1, nil, [0, 1, 2, 3, 4]),
            (.ellipsoid, 1, nil, [0, 2, 3, 4]),
            (.cylinder, 1, nil, [0, 2, 3, 4]),
            (.shell, 1, nil, [1, 2, 3]),
            (.walls, 1, nil, [1, 2]),
            (.interior, 1, nil, [0, 4]),
            (.frame, 1, nil, [1]),
            (.floor, 1, nil, [1]),
            (.ceiling, 1, nil, [3]),
            (.floor, 2, nil, [1, 4]),
            (.box, 1, [points[0]], [0]),
            (.ellipsoid, 1, [points[0], points[1]], [0]),
        ]
        let roots: [NBT] = points.enumerated().map { index, point in
            .compound([
                "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
                "Pos": .list(type: 6, [.double(Double(point.x) + 0.5), .double(Double(point.y)), .double(Double(point.z) + 0.5)]),
                "mod:typed": .long(9_007_199_254_740_993),
            ])
        }
        let values = try WorldEntity.read(.list(type: 10, roots), dataVersion: 3955)
        let source = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, entities: values)
        for (shape, thickness, cells, removed) in cases {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-removal-shape")) { address in
                address == source.address ? DocumentSource(column: source, digest: Data([1])) : nil
            }
            let edit = RegionEdit(
                selection: bounds, state: .air, shape: shape, cells: cells, removeEntities: true, thickness: thickness)
            _ = try await document.edit([edit], label: "Delete selection", id: UUID())
            let column = try await document.column(source.address)
            let expected = roots.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
            XCTAssertEqual(try EntityTree.roots(XCTUnwrap(column).entities), expected, shape.rawValue)
            for (index, point) in points.enumerated() {
                let expectedState = removed.contains(index) ? BlockState.air : BlockState(name: "minecraft:stone", properties: [:])
                XCTAssertEqual(column?.sections[0]?.state(point.x, point.y, point.z), expectedState, shape.rawValue)
            }
            _ = try await document.undo(id: UUID())
            let undone = try await document.column(source.address)
            XCTAssertEqual(undone, source, shape.rawValue)
            _ = try await document.redo(id: UUID())
            let redone = try await document.column(source.address)
            XCTAssertEqual(try EntityTree.roots(XCTUnwrap(redone).entities), expected, shape.rawValue)
        }
    }
}
