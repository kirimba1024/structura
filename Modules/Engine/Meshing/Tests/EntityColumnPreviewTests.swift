import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

final class EntityColumnPreviewTests: XCTestCase {
    private let owner = ColumnAddress(x: 0, z: 0)

    func testRelightingTheExcludedCreatureCannotCreateItsGeometryOrMask() throws {
        let materials = try TestResources.java1211Materials()
        let before = try EntityBudgetFixture.columns(long: true)
        var after = before
        var light = Data(repeating: 0, count: 2048)
        let index = 8 + 8 * 16 + 3 * 256
        light[index >> 1] = 11 << ((index & 1) * 4)
        after[owner]?.light?[0] = SavedLightSection(sky: Data(repeating: 0, count: 2048), block: light)
        let point = BlockPosition(x: 8, y: 2, z: 8)
        let geometry = try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: BlockSelection(point, point), state: .air)]),
            before: before, after: after, materials: materials)
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(geometry.changedCells, 0)
        XCTAssertEqual(before[owner]?.entities, after[owner]?.entities)
    }

    func testEditingExcludedCreatureDataPreservesTheEditWithoutShowingAFalseModel() throws {
        let materials = try TestResources.java1211Materials()
        let before = try EntityBudgetFixture.columns(long: true)
        let pig = try XCTUnwrap(before[owner]?.entities.last)
        guard case .compound(var data) = pig.data else { return XCTFail("Invalid pig fixture") }
        data["Health"] = .float(7)
        var after = before
        after[owner]?.entities[10] = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)]), dataVersion: 3955, containerColumn: owner).first)
        let geometry = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(geometry.changedCells, 2)
        XCTAssertEqual(after[owner]?.entities.count, 11)
        XCTAssertEqual(after[owner]?.entities.last?.data["ForeignLong"], pig.data["ForeignLong"])
        XCTAssertEqual(after[owner]?.entities.last?.data["ForeignEmpty"], .list(type: 4, []))
    }

    func testReorderingUnchangedRecordsUpdatesTheWholeColumnAdmission() throws {
        let materials = try TestResources.java1211Materials()
        let before = try EntityBudgetFixture.columns(long: true)
        let entities = try XCTUnwrap(before[owner]?.entities)
        let pig = try XCTUnwrap(entities.last)
        var after = before
        after[owner]?.entities = [pig] + Array(entities.dropLast())
        let geometry = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials).geometry
        XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(pig)])
        XCTAssertEqual(geometry.vertices.count / 6, 42)
        XCTAssertEqual(geometry.changedCells, 0)
    }

    func testMovingTheExcludedCreatureToAnotherOwnerUsesThatOwnersBudget() throws {
        let materials = try TestResources.java1211Materials()
        let before = try EntityBudgetFixture.columns(long: true)
        let pig = try XCTUnwrap(before[owner]?.entities.last)
        let destination = owner.offset(1, 0)
        let nodes = try EntityTree.translated([pig.data], by: SIMD3(16, 0, 0), dataVersion: 3955, scope: .entity)
        let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: destination).first)
        var after = before
        after[owner]?.entities.removeLast()
        after[destination]?.entities = [moved]
        let geometry = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry
        XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(moved)])
        XCTAssertEqual(geometry.vertices.count / 6, 42)
        XCTAssertEqual(geometry.changedCells, 2)
        XCTAssertEqual(moved.data["ForeignLong"], pig.data["ForeignLong"])
        XCTAssertEqual(try EntityPreview.contextColumns(for: [pig, moved]), Set([owner] + owner.neighbors + [destination] + destination.neighbors))
    }

    func testAnUnchangedColumnAndItsUnchangedLightingProduceNoOverlay() throws {
        let materials = try TestResources.java1211Materials()
        let columns = try EntityBudgetFixture.columns(long: false)
        let geometry = try EntityPreview.prepared(before: columns, after: columns, origin: .zero, materials: materials).geometry
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(geometry.changedCells, 0)
    }

    func testWholeColumnPreparationHonorsCancellation() throws {
        let materials = try TestResources.java1211Materials()
        let before = try EntityBudgetFixture.columns(long: true)
        let after = try EntityBudgetFixture.columns(long: false)
        let visits = Mutex(0)
        XCTAssertThrowsError(
            try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials) {
                try visits.withLock { count in
                    count += 1
                    if count == 64 { throw CancellationError() }
                }
            }
        ) { error in XCTAssertTrue(error is CancellationError) }
    }

    func testMissingModelsRejectThePreparedSceneInsteadOfPublishingAnEmptyCreatureSet() throws {
        let before = try EntityBudgetFixture.columns(long: true)
        let after = try EntityBudgetFixture.columns(long: false)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        XCTAssertThrowsError(try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials)) {
            XCTAssertTrue($0.localizedDescription.contains("models"))
        }
    }

    func testBoundedTextReusePreservesPositionsStylesTransformsAndTheWholePacket() throws {
        let materials = try TestResources.java1211Materials()
        var nodes = (0..<4).map { EntityBudgetFixture.display($0, count: 32) }
        for index in 1..<4 {
            guard case .compound(var fields) = nodes[index] else { return XCTFail("Invalid text fixture") }
            fields["Pos"] = .list(type: 6, [.double(Double(index * 2) + 1.5), .double(100), .double(1.5)])
            if index == 2 { fields["Rotation"] = .list(type: 5, [.float(45), .float(0)]) }
            if index == 3 { fields["shadow"] = .byte(0) }
            nodes[index] = .compound(fields)
        }
        let column = ChunkColumn(
            address: owner, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
            entities: try WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: owner))
        let empty = TerrainPacket(address: owner, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let mesher = ObjectMesher(library: try XCTUnwrap(materials.objects), materials: materials)
        var text = ObjectMesher.TextGeometry()
        var disabled = ObjectMesher.TextGeometry(limit: 0)
        let cached = try mesher.attach(to: empty, column: column, text: &text)
        let direct = try mesher.attach(to: empty, column: column, text: &disabled)
        XCTAssertEqual(text.hits, 1)
        XCTAssertGreaterThan(text.byteCount, 0)
        XCTAssertLessThanOrEqual(text.byteCount, text.limit)
        XCTAssertEqual(disabled.byteCount, 0)
        XCTAssertEqual(cached.objects.map(\.geometry.p0), direct.objects.map(\.geometry.p0))
        XCTAssertEqual(cached.objects.map(\.geometry.p1), direct.objects.map(\.geometry.p1))
        XCTAssertEqual(cached.objects.map(\.geometry.p2), direct.objects.map(\.geometry.p2))
        XCTAssertEqual(cached.objects.map(\.geometry.p3), direct.objects.map(\.geometry.p3))
        XCTAssertEqual(cached.objects.map(\.geometry.uv0), direct.objects.map(\.geometry.uv0))
        XCTAssertEqual(cached.objects.map(\.geometry.uv1), direct.objects.map(\.geometry.uv1))
        XCTAssertEqual(cached.objects.map(\.geometry.uv2), direct.objects.map(\.geometry.uv2))
        XCTAssertEqual(cached.objects.map(\.geometry.uv3), direct.objects.map(\.geometry.uv3))
        XCTAssertEqual(cached.objects.map(\.material), direct.objects.map(\.material))
        XCTAssertEqual(cached.entityRanges, direct.entityRanges)
        XCTAssertEqual(cached.billboards, direct.billboards)
        XCTAssertEqual(cached.effects, direct.effects)
        XCTAssertEqual(cached.issues, direct.issues)
    }
}
