import Workshop
import WorldModel
import XCTest

final class IsolateSpaceTests: XCTestCase {
    func testEmptySpaceHasEightCellsOnEveryAxis() throws {
        let value = IsolateSpace.empty(dataVersion: 3955)
        try value.validate()
        XCTAssertEqual(value.size, SIMD3(8, 8, 8))
        XCTAssertEqual(value.indices.count, 512)
        XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == .air })
        XCTAssertTrue(value.objects.isEmpty)
        XCTAssertTrue(value.entities?.isEmpty ?? true)
    }

    func testPaddingPreservesEveryOriginalCellTypedObjectAndEntity() throws {
        let position = BlockPosition(x: 1, y: 2, z: 3)
        let object = BlockEntity(
            position: position,
            data: .compound(["id": .string("minecraft:chest"), "x": .int(1), "y": .int(2), "z": .int(3), "Foreign": .list(type: 8, [])]))
        let entities = [entity("ghast", x: 0.25), entity("item", x: 1.75)]
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 3, 4), palette: [.init(name: "minecraft:chest", properties: [:]), .air],
            indices: (0..<24).map { UInt32($0 % 2) }, objects: [object], entities: entities, entityScope: .entity)
        let padded = try IsolateSpace.preparing(source)
        try padded.validate()
        XCTAssertEqual(padded.size, SIMD3(8, 8, 8))
        for y in 0..<8 {
            for z in 0..<8 {
                for x in 0..<8 {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(padded.state(point), x < 2 && y < 3 && z < 4 ? source.state(point) : .air)
                }
            }
        }
        XCTAssertEqual(padded.objects, source.objects)
        XCTAssertEqual(padded.entities, entities)
        XCTAssertEqual(padded.anchorScope, .entity)
        XCTAssertEqual(source.size, SIMD3(2, 3, 4))
        XCTAssertEqual(source.indices.count, 24)
    }

    func testEntityOnlyCopyKeepsItsOrdinaryStructureConversionAndExactData() throws {
        let entities = [entity("ghast", x: 0.25), entity("item", x: 0.75)]
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [],
            entities: entities, entityScope: .entity)
        let padded = try IsolateSpace.preparing(source)
        try padded.validate()
        XCTAssertEqual(padded.size, SIMD3(8, 8, 8))
        XCTAssertTrue(padded.isEntityOnly)
        XCTAssertEqual(padded.entities, entities)
        XCTAssertEqual(padded.anchorScope, source.anchorScope)
    }

    func testUnknownCellsStayUnknownAndLongInputsAreNotCropped() throws {
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(12, 1, 9), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: BlockClipboard.omitted, count: 107) + [0], objects: [])
        let padded = try IsolateSpace.preparing(source)
        XCTAssertEqual(padded.size, SIMD3(12, 8, 9))
        XCTAssertNil(padded.state(.zero))
        XCTAssertEqual(padded.state(.init(x: 11, y: 0, z: 8)), source.palette[0])
        XCTAssertEqual(padded.state(.init(x: 11, y: 7, z: 8)), .air)
        let large = BlockClipboard(dataVersion: 3955, size: SIMD3(9, 10, 11), palette: [.air], indices: Array(repeating: 0, count: 990), objects: [])
        let preserved = try IsolateSpace.preparing(large)
        XCTAssertEqual(preserved.size, large.size)
        XCTAssertEqual(preserved.indices, large.indices)
    }

    func testPaddingCannotRejectAnOtherwiseValidCaptureAtTheCellLimit() throws {
        let width = BlockClipboard.cellLimit / 64 + 1
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(width, 1, 1), palette: [.air], indices: Array(repeating: 0, count: width), objects: [])
        let preserved = try IsolateSpace.preparing(source)
        XCTAssertEqual(preserved.size, source.size)
        XCTAssertEqual(preserved.indices, source.indices)
    }

    func testPaddingCannotRejectAFullPaletteWithoutAir() throws {
        let palette = (0..<65536).map { BlockState(name: "test:block_\($0)", properties: [:]) }
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: palette, indices: [0], objects: [])
        let preserved = try IsolateSpace.preparing(source)
        XCTAssertEqual(preserved.size, source.size)
        XCTAssertEqual(preserved.palette, palette)
        XCTAssertEqual(preserved.indices, source.indices)
    }

    func testInvalidInputIsRejectedBeforeAllocatingPadding() throws {
        let invalid = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0], objects: [])
        XCTAssertThrowsError(try IsolateSpace.preparing(invalid))
    }

    private func entity(_ id: String, x: Double) -> NBT {
        .compound([
            "id": .string("minecraft:" + id), "Pos": .list(type: 6, [.double(x), .double(0.5), .double(0.75)]),
            "UUID": .ints([1, 2, 3, id == "ghast" ? 4 : 5]), "Foreign": .compound(["Short": .short(7), "Empty": .list(type: 8, [])]),
        ])
    }
}
