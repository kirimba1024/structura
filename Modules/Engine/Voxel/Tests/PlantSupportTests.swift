import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

@testable import Voxel

final class PlantSupportTests: XCTestCase {
    private let point = BlockPosition(x: 15, y: 16, z: 15)

    func testKnownSingleCellPlantsLoseOnlyTheirUnsupportedCellAcrossSchemas() throws {
        for version in [3700, 3837, 3955] {
            for plant in [
                "wheat", "carrots", "potatoes", "beetroots", "pumpkin_stem[age=7]", "melon_stem[age=7]", "torchflower_crop[age=1]",
                "sweet_berry_bush[age=3]", "oak_sapling[stage=1]", "dandelion", "dead_bush", "wither_rose",
            ] {
                let source = try column(plant: BlockCatalog.resolve(plant), version: version)
                let result = try corrections(source)
                XCTAssertEqual(result.edits.count, 1)
                XCTAssertEqual(result.edits.first?.cells, [point])
                XCTAssertEqual(result.edits.first?.pattern?.state(at: point, in: result.edits[0].selection), .air)
                XCTAssertEqual(result.dependencies, [point.column])
                XCTAssertTrue(result.blocks.contains(point))
            }
        }
    }

    func testUnknownPropertiesVersionAndProtectedBlockDataRefuseRemoval() throws {
        let wheat = try BlockCatalog.resolve("wheat")
        var variants = [
            try column(plant: wheat, version: 3465),
            try column(plant: BlockState(name: "minecraft:wheat", properties: ["age": "100"])),
            try column(plant: wheat, soil: BlockState(name: "example:soil", properties: [:])),
        ]
        var object = try column(plant: wheat)
        object.blockEntities = [BlockEntity(position: point, data: .compound(["id": .string("example:foreign"), "Value": .long(42)]))]
        variants.append(object)
        for position in [nil, point.vector] {
            var quarantined = try column(plant: wheat)
            quarantined.quarantined = [
                QuarantinedRecord(
                    column: point.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([1]), reason: "Unknown", position: position)
            ]
            variants.append(quarantined)
        }
        for source in variants { XCTAssertThrowsError(try corrections(source)) }
    }

    func testBoundsNoChangedSupportAndCancellationDoNotDeleteUnrelatedCells() throws {
        let source = try column(plant: BlockCatalog.resolve("wheat"))
        let floor = point + SIMD3(0, -1, 0)
        XCTAssertTrue(try corrections(source, bounds: BlockSelection(floor, floor)).edits.isEmpty)
        XCTAssertTrue(try HorizontalConnections.corrections(in: [point.column: source], before: [:], changed: [:], edits: [], bounds: nil).edits.isEmpty)
        XCTAssertThrowsError(try corrections(source, check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
        let unknown = try column(plant: BlockState(name: "example:plant", properties: [:]))
        XCTAssertTrue(try corrections(unknown).edits.isEmpty)
    }

    func testPreviewIncludesTheRemovedPlantOutsideTheOriginalFloorStroke() throws {
        let plant = try BlockCatalog.resolve("wheat")
        let before = try column(plant: plant, soil: BlockCatalog.resolve("farmland"))
        var after = try column(plant: plant)
        let result = try corrections(after)
        for edit in result.edits {
            var sections = after.sections
            for change in try BlockFill.changes(in: after, edit: edit) { sections[change.page.y] = change.page }
            after = ChunkColumn(address: after.address, dataVersion: after.dataVersion, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        let floor = point + SIMD3(0, -1, 0)
        let request = RegionEdit(selection: BlockSelection(floor, floor), state: .air, cells: [floor])
        let groups = try EditPreview.groups([request])
        let geometry = try EditPreview.geometry(
            groups, before: [point.column: before], after: [point.column: after], materials: TestResources.java1211Materials())
        XCTAssertEqual(Set(geometry.replacedBlocks), [floor, point])
        XCTAssertFalse(geometry.vertices.isEmpty)
    }

    func testPlantCandidatesUseTheSharedLimitEvenWhenTheSoilIsCompatible() throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let other = BlockPosition(x: 14, y: 16, z: 15)
        indices[other.index] = 1
        let floor = point + SIMD3(0, -1, 0)
        let second = other + SIMD3(0, -1, 0)
        var ground = [UInt16](repeating: 0, count: 4096)
        ground[floor.index] = 1
        ground[second.index] = 1
        let source = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [
                1: SectionPage(y: 1, palette: [.air, try BlockCatalog.resolve("wheat")], indices: indices),
                0: SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("farmland")], indices: ground),
            ],
            sourceBytes: 0, fingerprint: 0)
        var mask = Data(repeating: 0, count: 512)
        for p in [floor, second] { mask[p.index >> 3] |= 1 << (p.index & 7) }
        XCTAssertThrowsError(
            try PlantSupports.updates(
                in: [point.column: source], before: [point.column: source], changed: [point.column: [0: mask]], bounds: nil, limit: 1, check: {}))
        let result = try PlantSupports.updates(
            in: [point.column: source], before: [point.column: source], changed: [point.column: [0: mask]], bounds: nil, limit: 2, check: {})
        XCTAssertEqual(result.candidates, 2)
        XCTAssertTrue(result.states.isEmpty)
    }

    private func corrections(
        _ source: ChunkColumn, bounds: BlockSelection? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> HorizontalConnections.Update {
        let floor = point + SIMD3(0, -1, 0)
        var mask = Data(repeating: 0, count: 512)
        mask[floor.index >> 3] |= 1 << (floor.index & 7)
        var request = RegionEdit(selection: BlockSelection(floor, floor), state: .air, cells: [floor])
        request = try request.updatingConnections(true)
        return try HorizontalConnections.corrections(
            in: [point.column: source], before: [:], changed: [point.column: [floor.section: mask]], edits: [request], bounds: bounds, check: check)
    }

    private func column(plant: BlockState, soil: BlockState = .air, version: Int = 3955) throws -> ChunkColumn {
        let below = point + SIMD3(0, -1, 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        var ground = [UInt16](repeating: 0, count: 4096)
        ground[below.index] = 1
        return ChunkColumn(
            address: point.column, dataVersion: version,
            sections: [
                point.section: SectionPage(y: point.section, palette: [.air, plant], indices: indices),
                below.section: SectionPage(y: below.section, palette: [.air, soil], indices: ground),
            ], sourceBytes: 0, fingerprint: 0)
    }
}
