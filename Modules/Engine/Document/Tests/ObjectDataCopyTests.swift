import Document
import Formats
import Voxel
import WorldModel
import XCTest

final class ObjectDataCopyTests: XCTestCase {
    func testBlockCopyValidatesTheBaselineAndIdentityAndPreservesTypedUnknownData() throws {
        let point = BlockPosition(x: 5, y: 12, z: -3)
        let root: NBT = .compound([
            "id": .string("minecraft:chest"), "Items": .list(type: 10, []), "Unknown": .long(9_007_199_254_740_993), "Empty": .list(type: 8, []),
        ])
        let object = BlockEntity(position: .zero, data: root).moved(to: .zero)
        let neighbor = try SNBT.decode("{id:'minecraft:pig',UUID:[I;1,2,3,4],Pos:[0.25d,0d,0.5d]}")
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0], objects: [object],
            entities: [neighbor])
        let request = SelectionRequest(selection: BlockSelection(point, point))
        let baseline = try SNBT.encode(object.moved(to: point).data)
        let changed = try InventoryEditing.update(SNBT.decode(baseline), slot: 0, item: "minecraft:diamond", count: 7, dataVersion: 3955)
        let copy = try ObjectDataCopy.build(original: value, request: request, text: SNBT.encode(changed), baseline: baseline)
        XCTAssertEqual(copy.objects.first?.data["Items"]?.items.first?["count"], .int(7))
        XCTAssertEqual(copy.objects.first?.data["Unknown"], root["Unknown"])
        XCTAssertEqual(copy.objects.first?.data["Empty"], .list(type: 8, []))
        XCTAssertEqual(copy.objects.first?.position, .zero)
        XCTAssertEqual(copy.objects.first?.data["x"], .int(0))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items, [])
        XCTAssertTrue(copy.entities?.isEmpty ?? true)
        XCTAssertEqual(value.entities, [neighbor])
        XCTAssertThrowsError(try ObjectDataCopy.build(original: value, request: request, text: "{id:'minecraft:furnace'}", baseline: baseline))
        XCTAssertThrowsError(try ObjectDataCopy.build(original: value, request: request, text: baseline, baseline: "{id:'minecraft:chest',Unknown:1L}"))
    }

    func testDroppedItemCopyNormalizesOnlyItsPositionAndRejectsAnInvalidCount() throws {
        let root = try SNBT.decode(
            "{id:'minecraft:item',UUID:[I;1,2,3,4],Pos:[5.25d,12d,-2.5d],Item:{id:'minecraft:diamond',count:7,components:{'mod:custom':99L}},Unknown:42L}")
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [root])).first)
        let point = BlockPosition(x: 5, y: 12, z: -3)
        let request = SelectionRequest(selection: BlockSelection(point, point), entity: entity)
        let local = try EntityTree.translated([root], by: -point.vector, dataVersion: 3955, scope: .entity)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: local, entityScope: .entity)
        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, [root])]))
        let copy = try ObjectDataCopy.build(original: value, request: request, text: text, baseline: text)
        XCTAssertTrue(copy.isEntityOnly)
        XCTAssertEqual(copy.entities?.first?["Item"], root["Item"])
        XCTAssertEqual(copy.entities?.first?["Unknown"], .long(42))
        XCTAssertEqual(try EntityTree.position(try XCTUnwrap(copy.entities?.first)), .zero)
        let invalid = try NBTPath(components: [.key("Entities"), .index(0), .key("Item"), .key("count")]).replacing(in: SNBT.decode(text), with: .int(0))
        XCTAssertThrowsError(try ObjectDataCopy.build(original: value, request: request, text: SNBT.encode(invalid), baseline: text))
    }
}
