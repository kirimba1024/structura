import Assets
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class IsolationReuseTests: XCTestCase {
    func testOnePaintRebuildsItsNineColumnsAndMatchesFullPreparation() throws {
        let materials = materials()
        let bounds = BlockSelection(.zero, .init(x: 127, y: 15, z: 127))
        var columns = Dictionary(uniqueKeysWithValues: bounds.columns.map { ($0, column($0)) })
        var versions = columns.mapValues { _ in version(1) }
        let original = try prepare(bounds, columns: columns, materials: materials, versions: versions)
        XCTAssertEqual(original.rebuilt.count, 64)
        let point = BlockPosition(x: 63, y: 8, z: 63)
        let previous = try XCTUnwrap(columns[point.column])
        columns[point.column] = changing(previous, at: point)
        versions[point.column] = version(2)
        let local = try prepare(
            bounds, columns: columns, previous: [point.column: previous], materials: materials, versions: versions, reusing: original)
        XCTAssertEqual(local.rebuilt, Set([point.column] + point.column.neighbors))
        XCTAssertTrue(local.isReusable)
        XCTAssertLessThan(local.cacheByteCount, 8 << 20)
        try assertEqual(local, prepare(bounds, columns: columns, previous: [point.column: previous], materials: materials, versions: versions))
        let unchanged = try prepare(
            bounds, columns: columns, previous: [point.column: previous], materials: materials, versions: versions, reusing: local)
        XCTAssertTrue(unchanged.rebuilt.isEmpty)
        try assertEqual(unchanged, local)
    }

    func testOutsideAdditionsUndoRemovalAndRedoMatchTheFullMaskAndNeighbors() throws {
        let materials = materials()
        let bounds = BlockSelection(.zero, .init(x: 31, y: 15, z: 15))
        let original = Dictionary(uniqueKeysWithValues: bounds.columns.map { ($0, column($0)) })
        var columns = original
        var versions = original.mapValues { _ in version(1) }
        let first = try prepare(bounds, columns: columns, materials: materials, versions: versions)
        let point = BlockPosition(x: -1, y: 8, z: 1)
        let before = column(point.column)
        columns[point.column] = changing(before, at: point)
        versions[point.column] = version(2)
        let added = try prepare(bounds, columns: columns, previous: [point.column: before], materials: materials, versions: versions, reusing: first)
        XCTAssertEqual(added.mask.additions, [point])
        XCTAssertEqual(added.rebuilt, [point.column, .init(x: 0, z: 0)])
        try assertEqual(added, prepare(bounds, columns: columns, previous: [point.column: before], materials: materials, versions: versions))
        let originalVersions = original.mapValues { _ in version(1) }
        let undone = try prepare(bounds, columns: original, materials: materials, versions: originalVersions, reusing: added)
        XCTAssertTrue(undone.mask.additions.isEmpty)
        XCTAssertEqual(undone.rebuilt, [.init(x: 0, z: 0)])
        try assertEqual(undone, first)
        let redone = try prepare(bounds, columns: columns, previous: [point.column: before], materials: materials, versions: versions, reusing: undone)
        try assertEqual(redone, added)
    }

    func testSourceIdentityMaterialIdentityAndBoundsCannotReuseOldGeometry() throws {
        let materials = materials()
        let bounds = BlockSelection(.zero, .init(x: 47, y: 15, z: 15))
        let columns = Dictionary(uniqueKeysWithValues: bounds.columns.map { ($0, column($0)) })
        var versions = columns.mapValues { _ in version(1) }
        let first = try prepare(bounds, columns: columns, materials: materials, versions: versions)
        versions[.init(x: 1, z: 0)] = .init(source: Data([2]), document: DocumentColumnVersion(pages: [0: Data([1])]))
        let changedSource = try prepare(bounds, columns: columns, materials: materials, versions: versions, reusing: first)
        XCTAssertEqual(changedSource.rebuilt.count, 3)
        let other = self.materials()
        XCTAssertEqual(materials.fingerprint, other.fingerprint)
        XCTAssertNotEqual(materials.identity, other.identity)
        let changedMaterials = try prepare(bounds, columns: columns, materials: other, versions: versions, reusing: changedSource)
        XCTAssertEqual(changedMaterials.rebuilt.count, 3)
        let smaller = BlockSelection(.init(x: 2, y: 2, z: 2), .init(x: 45, y: 13, z: 13))
        let changedBounds = try prepare(smaller, columns: columns, materials: other, versions: versions, reusing: changedMaterials)
        XCTAssertEqual(changedBounds.rebuilt.count, 3)
        try assertEqual(changedBounds, prepare(smaller, columns: columns, materials: other, versions: versions))
        let unknownVersion = try prepare(bounds, columns: columns, materials: materials, versions: [:], reusing: first)
        XCTAssertEqual(unknownVersion.rebuilt.count, 3)
        XCTAssertFalse(unknownVersion.isReusable)
    }

    func testReuseStillHonorsFaceBudgetCancellationAndTheRetainedMemoryLimit() throws {
        let materials = materials()
        let address = ColumnAddress(x: 0, z: 0)
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let columns = [address: column(address)]
        let versions = [address: version(1)]
        let first = try prepare(bounds, columns: columns, materials: materials, versions: versions)
        XCTAssertThrowsError(
            try IsolationMesher.prepare(
                in: bounds, entity: nil, changes: [], columns: columns, previous: [:], materials: materials, faceLimit: 0,
                versions: versions, reusing: first))
        XCTAssertThrowsError(
            try IsolationMesher.prepare(
                in: bounds, entity: nil, changes: [], columns: columns, previous: [:], materials: materials, faceLimit: 100_000,
                versions: versions, reusing: first, check: { throw CancellationError() })
        ) { XCTAssertTrue($0 is CancellationError) }
        let expensive = [address: column(address, sourceBytes: IsolationMesher.cacheByteLimit + 1)]
        let oversized = try prepare(bounds, columns: expensive, materials: materials, versions: [address: version(2)], reusing: first)
        XCTAssertFalse(oversized.isReusable)
        XCTAssertGreaterThan(oversized.cacheByteCount, IsolationMesher.cacheByteLimit)
        let repeated = try prepare(bounds, columns: expensive, materials: materials, versions: [address: version(2)], reusing: oversized)
        XCTAssertEqual(repeated.rebuilt, [address])
        try assertEqual(repeated, oversized)
    }

    func testTwoStorageOwnersKeepTheirSharedOutsideCellWhenOneMoveIsUndone() throws {
        func entity(_ x: Double, id: Int32) throws -> [WorldEntity] {
            try WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, id]),
                            "Pos": .list(type: 6, [.double(x), .double(8), .double(2.5)]),
                        ])
                    ]))
        }
        let materials = materials()
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let a = ColumnAddress(x: 0, z: 0)
        let b = ColumnAddress(x: 2, z: 0)
        let original = [a: try column(a, entities: entity(2.5, id: 1)), b: try column(b, entities: entity(34.5, id: 2))]
        let current = [a: try column(a, entities: entity(20.5, id: 1)), b: try column(b, entities: entity(20.5, id: 2))]
        let initial = try prepare(bounds, columns: original, materials: materials, versions: [a: version(1), b: version(1)])
        let both = try prepare(
            bounds, columns: current, previous: original, materials: materials, versions: [a: version(2), b: version(2)], reusing: initial)
        let remaining = [a: original[a]!, b: current[b]!]
        let undone = try prepare(
            bounds, columns: remaining, previous: [b: original[b]!], materials: materials,
            versions: [a: version(1), b: version(2)], reusing: both)
        XCTAssertEqual(undone.mask.additions, [.init(x: 20, y: 8, z: 2)])
        XCTAssertTrue(undone.mask.containsEntity(current[b]!.entities[0]))
        try assertEqual(
            undone, prepare(bounds, columns: remaining, previous: [b: original[b]!], materials: materials, versions: [a: version(1), b: version(2)]))
    }

    func testMovedNativeEntityMatchesFullGeometryInBothIsolationScopes() throws {
        let materials = try TestResources.java1211Materials()
        let address = ColumnAddress(x: 0, z: 0)
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let root: NBT = .compound([
            "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(2.5), .double(8), .double(2.5)]), "Foreign": .list(type: 12, []),
        ])
        guard case .compound(var moved) = root else { return XCTFail("Entity root") }
        moved["Pos"] = .list(type: 6, [.double(20.5), .double(8), .double(2.5)])
        let originalEntities = try WorldEntity.read(.list(type: 10, [root]))
        let movedEntities = try WorldEntity.read(.list(type: 10, [.compound(moved)]))
        let original = column(address, entities: originalEntities)
        let current = column(address, entities: movedEntities)
        for entity in [nil, originalEntities.first] {
            let first = try prepare(bounds, entity: entity, columns: [address: original], materials: materials, versions: [address: version(1)])
            let local = try prepare(
                bounds, entity: entity, columns: [address: current], previous: [address: original], materials: materials,
                versions: [address: version(2)], reusing: first)
            let full = try prepare(
                bounds, entity: entity, columns: [address: current], previous: [address: original], materials: materials, versions: [address: version(2)])
            XCTAssertFalse(local.packets.flatMap(\.objects).isEmpty)
            XCTAssertEqual(local.mask.additions, [.init(x: 20, y: 8, z: 2)])
            try assertEqual(local, full)
            let unchanged = try prepare(
                bounds, entity: entity, columns: [address: current], previous: [address: original], materials: materials,
                versions: [address: version(2)], reusing: local)
            XCTAssertTrue(unchanged.rebuilt.isEmpty)
            try assertEqual(unchanged, full)
        }
    }

    private func version(_ value: UInt8) -> IsolationMesher.Version {
        .init(source: Data([1]), document: DocumentColumnVersion(pages: [0: Data([value])]))
    }

    private func materials() -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
    }

    private func column(_ address: ColumnAddress, sourceBytes: Int = 0, entities: [WorldEntity] = []) -> ChunkColumn {
        let page = SectionPage(
            y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: (0..<4096).map { UInt16($0 >> 8 < 8 ? 1 : 0) })
        return ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: sourceBytes, fingerprint: 1, entities: entities)
    }

    private func changing(_ column: ChunkColumn, at point: BlockPosition) -> ChunkColumn {
        var indices = Array(column.sections[0]!.indices)
        indices[point.index] = 1
        return ChunkColumn(
            address: column.address, dataVersion: column.dataVersion,
            sections: [0: SectionPage(y: 0, palette: column.sections[0]!.palette, indices: indices)], sourceBytes: 0, fingerprint: 1)
    }

    private func prepare(
        _ bounds: BlockSelection, entity: WorldEntity? = nil, columns: [ColumnAddress: ChunkColumn], previous: [ColumnAddress: ChunkColumn] = [:],
        materials: MaterialLibrary, versions: [ColumnAddress: IsolationMesher.Version], reusing: IsolationMesher.Result? = nil
    ) throws -> IsolationMesher.Result {
        try IsolationMesher.prepare(
            in: bounds, entity: entity, changes: Set(previous.keys), columns: columns, previous: previous, materials: materials, faceLimit: 100_000,
            versions: versions, reusing: reusing)
    }

    private func assertEqual(_ actual: IsolationMesher.Result, _ expected: IsolationMesher.Result, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(actual.mask.source, expected.mask.source, file: file, line: line)
        XCTAssertEqual(actual.mask.additions, expected.mask.additions, file: file, line: line)
        XCTAssertEqual(actual.mask.extent, expected.mask.extent, file: file, line: line)
        XCTAssertEqual(actual.packets.map(\.address), expected.packets.map(\.address), file: file, line: line)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for (a, b) in zip(actual.packets, expected.packets) {
            for (left, right) in [(a.opaque, b.opaque), (a.translucent, b.translucent), (a.overlays, b.overlays)] {
                XCTAssertEqual(
                    left.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] },
                    right.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] }, file: file, line: line)
            }
            XCTAssertEqual(a.objects.count, b.objects.count, file: file, line: line)
            for (left, right) in zip(a.objects, b.objects) {
                XCTAssertEqual(left.material, right.material, file: file, line: line)
                XCTAssertEqual(
                    [left.geometry.p0, left.geometry.p1, left.geometry.p2, left.geometry.p3],
                    [right.geometry.p0, right.geometry.p1, right.geometry.p2, right.geometry.p3], file: file, line: line)
                XCTAssertEqual(
                    [left.geometry.uv0, left.geometry.uv1, left.geometry.uv2, left.geometry.uv3],
                    [right.geometry.uv0, right.geometry.uv1, right.geometry.uv2, right.geometry.uv3], file: file, line: line)
            }
            XCTAssertEqual(a.minimumY, b.minimumY, file: file, line: line)
            XCTAssertEqual(a.maximumY, b.maximumY, file: file, line: line)
            XCTAssertEqual(a.sourceFingerprint, b.sourceFingerprint, file: file, line: line)
            XCTAssertEqual(a.approximateStates, b.approximateStates, file: file, line: line)
            XCTAssertEqual(a.issues, b.issues, file: file, line: line)
            XCTAssertEqual(a.billboards, b.billboards, file: file, line: line)
            XCTAssertEqual(try encoder.encode(a.entityRanges), try encoder.encode(b.entityRanges), file: file, line: line)
            XCTAssertEqual(try encoder.encode(a.weather), try encoder.encode(b.weather), file: file, line: line)
            XCTAssertEqual(try encoder.encode(a.effects), try encoder.encode(b.effects), file: file, line: line)
        }
    }
}
