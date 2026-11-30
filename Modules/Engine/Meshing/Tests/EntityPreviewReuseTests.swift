import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class EntityPreviewReuseTests: XCTestCase {
    private static let materials = Result { try TestResources.java1211Materials() }
    private let owner = ColumnAddress(x: 0, z: 0)

    func testRepeatedDensePosesMatchFullPreparationWithOneSourceBuild() throws {
        let materials = try Self.materials.get()
        let before = try EntityBudgetFixture.columns(long: false)
        var reuse = EntityPreview.Reuse()
        var durations: [Double] = []
        var referenceTimes: [Double] = []
        for index in 0..<32 {
            let after = try movedPig(in: before, by: Double(index + 1) / 64)
            let started = ProcessInfo.processInfo.systemUptime
            let fast = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
            durations.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            if index == 0 || index == 31 {
                let start = ProcessInfo.processInfo.systemUptime
                let reference = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false)
                referenceTimes.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                equal(fast.geometry, reference.geometry)
            }
        }
        XCTAssertEqual(reuse.baseBuilds, 1)
        XCTAssertEqual(reuse.columnBuilds, 0)
        XCTAssertEqual(reuse.fastUpdates, 32)
        XCTAssertEqual(reuse.hits, 31)
        XCTAssertGreaterThan(reuse.byteCount, 0)
        XCTAssertLessThanOrEqual(reuse.byteCount, reuse.limit)
        let warm = durations.dropFirst().sorted()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let result: [String: Double] = [
            "poses": 32, "cold_ms": durations[0], "warm_median_ms": warm[warm.count / 2], "warm_max_ms": warm.last ?? 0,
            "reference_mean_ms": referenceTimes.reduce(0, +) / Double(referenceTimes.count),
            "retained_accounted_bytes": Double(reuse.byteCount), "base_builds": Double(reuse.baseBuilds), "full_after_builds": Double(reuse.columnBuilds),
        ]
        try JSONEncoder().encode(result).write(to: root.appendingPathComponent("build/dev/entity-pose-reuse-verification.json"), options: .atomic)
    }

    func testExcludedCreatureStaysExcludedDuringRepeatedMoves() throws {
        let materials = try Self.materials.get()
        let before = try EntityBudgetFixture.columns(long: true)
        var reuse = EntityPreview.Reuse()
        for delta in [0.25, 0.5, 0.75] {
            let after = try movedPig(in: before, by: delta)
            let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
            XCTAssertTrue(ready.geometry.vertices.isEmpty)
            XCTAssertTrue(ready.geometry.replacedEntities.isEmpty)
            XCTAssertEqual(ready.geometry.changedCells, 2)
        }
        XCTAssertEqual(reuse.baseBuilds, 1)
        XCTAssertEqual(reuse.fastUpdates, 3)
    }

    func testChangingGeometryCostUsesTheWholeColumnAgain() throws {
        let materials = try Self.materials.get()
        let before = try EntityBudgetFixture.columns(long: false)
        var reuse = EntityPreview.Reuse()
        _ = try EntityPreview.prepared(
            before: before, after: movedPig(in: before, by: 0.25), origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        var after = before
        after[owner]?.entities[9] = try XCTUnwrap(
            WorldEntity.read(.list(type: 10, [EntityBudgetFixture.display(9, count: 4096)]), dataVersion: 3955, containerColumn: owner).first)
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry)
        XCTAssertEqual(reuse.fastUpdates, 1)
        XCTAssertEqual(reuse.columnBuilds, 1)
        XCTAssertEqual(reuse.baseBuilds, 1)
    }

    func testChangedSourceInputsInvalidateAdmissionEvenWithTheSameFingerprint() throws {
        let materials = try Self.materials.get()
        var before = try EntityBudgetFixture.columns(long: false)
        var reuse = EntityPreview.Reuse()
        _ = try EntityPreview.prepared(
            before: before, after: movedPig(in: before, by: 0.25), origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        var block = Data(repeating: 0, count: 2048)
        let index = 8 + 8 * 16 + 3 * 256
        block[index >> 1] = 11 << ((index & 1) * 4)
        before[owner]?.light?[0] = SavedLightSection(sky: Data(repeating: 0, count: 2048), block: block)
        let after = try movedPig(in: before, by: 0.25)
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry)
        XCTAssertEqual(reuse.baseBuilds, 2)
        XCTAssertEqual(reuse.hits, 0)
    }

    func testChangedMaterialsInvalidateTheSameSourceSnapshot() throws {
        let materials = try Self.materials.get()
        let before = try EntityBudgetFixture.columns(long: false)
        let after = try movedPig(in: before, by: 0.25)
        var reuse = EntityPreview.Reuse()
        _ = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        var layers = materials.layers
        layers["structura:reuse-epoch"] = 0
        let changed = MaterialLibrary(
            textures: materials.textures, layers: layers, models: materials.models, objects: materials.objects,
            animations: materials.animations, biomes: materials.biomes, guide: materials.guide, atmosphere: materials.atmosphere,
            sourceArchives: materials.sourceArchives, portals: materials.portals, creativeCatalog: materials.creativeCatalog,
            surfaceRules: materials.surfaceRules, blockCatalog: materials.blockCatalog)
        XCTAssertNotEqual(materials.fingerprint, changed.fingerprint)
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: changed, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: changed, showsRemovals: false).geometry)
        XCTAssertEqual(reuse.baseBuilds, 2)
        XCTAssertEqual(reuse.hits, 0)
    }

    func testTinyRetentionBudgetAndAnAbsentSourceDoNotCreateAnUnboundedCache() throws {
        let materials = try Self.materials.get()
        let before = try EntityBudgetFixture.columns(long: false)
        var reuse = EntityPreview.Reuse(limit: 1)
        for _ in 0..<2 {
            _ = try EntityPreview.prepared(before: before, after: movedPig(in: before, by: 0.25), origin: .zero, materials: materials, reuse: &reuse)
        }
        XCTAssertEqual(reuse.byteCount, 0)
        XCTAssertEqual(reuse.baseBuilds, 2)
        var empty = try XCTUnwrap(before[owner])
        empty.entities = [try XCTUnwrap(empty.entities.last)]
        let ready = try EntityPreview.prepared(before: [:], after: [owner: empty], origin: .zero, materials: materials, reuse: &reuse)
        XCTAssertEqual(ready.geometry.vertices.count / 6, 42)
        XCTAssertEqual(reuse.byteCount, 0)
    }

    func testBillboardMotionUsesTheCompleteTransformBudget() throws {
        let materials = try Self.materials.get()
        var before = try EntityBudgetFixture.columns(long: false)
        let original = try XCTUnwrap(before[owner]?.entities[9])
        guard case .compound(var fields) = original.data else { return XCTFail("Invalid text fixture") }
        fields["billboard"] = .string("center")
        before[owner]?.entities[9] = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)]), dataVersion: 3955, containerColumn: owner).first)
        var reuse = EntityPreview.Reuse()
        _ = try EntityPreview.prepared(before: before, after: movedPig(in: before, by: 0.25), origin: .zero, materials: materials, reuse: &reuse)
        var after = before
        let source = try XCTUnwrap(before[owner]?.entities[9])
        after[owner]?.entities[9] = try moved(source, by: 0.25)
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry)
        XCTAssertEqual(reuse.fastUpdates, 1)
        XCTAssertEqual(reuse.columnBuilds, 1)
    }

    func testDuplicateRenderKeysKeepEveryUnchangedInstanceThroughTheFullPath() throws {
        let materials = try Self.materials.get()
        var before = try EntityBudgetFixture.columns(long: false)
        let pig = try XCTUnwrap(before[owner]?.entities.last)
        before[owner]?.entities.append(pig)
        var after = before
        after[owner]?.entities[10] = try moved(pig, by: 0.25)
        var reuse = EntityPreview.Reuse()
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry)
        XCTAssertEqual(ready.geometry.vertices.count / 6, 84)
        XCTAssertEqual(reuse.fastUpdates, 0)
        XCTAssertEqual(reuse.columnBuilds, 1)
    }

    func testMovingAVehicleAndItsPassengerUsesTheCompleteComposition() throws {
        let materials = try Self.materials.get()
        var before = try EntityBudgetFixture.columns(long: false)
        let pig = try XCTUnwrap(before[owner]?.entities.last)
        guard case .compound(var child) = pig.data, case .compound(var parent) = pig.data else { return XCTFail("Invalid pig fixture") }
        child["UUID"] = .ints([0, 0, 0, 101])
        parent["Passengers"] = .list(type: 10, [.compound(child)])
        before[owner]?.entities = try WorldEntity.read(.list(type: 10, [.compound(parent)]), dataVersion: 3955, containerColumn: owner)
        let moved = try EntityTree.translated([.compound(parent)], by: SIMD3(0.25, 0, 0), dataVersion: 3955, scope: .entity)
        var after = before
        after[owner]?.entities = try WorldEntity.read(.list(type: 10, moved), dataVersion: 3955, containerColumn: owner)
        var reuse = EntityPreview.Reuse()
        let ready = try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
        equal(ready.geometry, try EntityPreview.prepared(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false).geometry)
        XCTAssertEqual(reuse.fastUpdates, 0)
        XCTAssertEqual(reuse.columnBuilds, 1)
    }

    private func movedPig(in columns: [ColumnAddress: ChunkColumn], by delta: Double) throws -> [ColumnAddress: ChunkColumn] {
        var result = columns
        let pig = try XCTUnwrap(columns[owner]?.entities.last)
        result[owner]?.entities[10] = try moved(pig, by: delta)
        return result
    }

    private func moved(_ entity: WorldEntity, by delta: Double) throws -> WorldEntity {
        let nodes = try EntityTree.translated([entity.data], by: SIMD3(delta, 0, 0), dataVersion: 3955, scope: .entity)
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: owner, vehicle: entity.vehicle).first)
    }

    private func equal(_ actual: PreviewGeometry, _ expected: PreviewGeometry, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.changedCells, expected.changedCells, file: file, line: line)
        XCTAssertEqual(actual.replacedEntities, expected.replacedEntities, file: file, line: line)
        XCTAssertEqual(actual.effects, expected.effects, file: file, line: line)
        XCTAssertEqual(actual.billboards, expected.billboards, file: file, line: line)
        XCTAssertEqual(actual.vertices.count, expected.vertices.count, file: file, line: line)
        for (index, pair) in zip(actual.vertices, expected.vertices).enumerated() {
            let (a, b) = pair
            XCTAssertLessThan(simd_length(actual.position(at: index) - expected.position(at: index)), 0.0001, file: file, line: line)
            XCTAssertEqual(a.position.w, b.position.w, file: file, line: line)
            XCTAssertEqual(a.texture, b.texture, file: file, line: line)
            XCTAssertEqual(a.color, b.color, file: file, line: line)
        }
    }
}
