import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class CropPlacementWorldTests: XCTestCase {
    func testRejectedCropPaintKeepsTheSavedAnvilCopyAndOriginalFixtureUntouched() async throws {
        let original = try TestResources.repositoryURL("fixtures/vanilla-server/1.21.1-plants")
        let originalBytes = try bytes(original)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-crop-soil-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let world = directory.appendingPathComponent("world")
        try FileManager.default.copyItem(at: original, to: world)
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        let point = BlockPosition(x: 505, y: 64, z: 15)
        let soil = point + SIMD3(0, -1, 0)
        _ = try await document.fill(BlockSelection(soil, soil), with: BlockCatalog.resolve("stone"), id: UUID())
        _ = try await document.save()
        let saved = try bytes(world)
        let initialHistory = await document.history()
        for (name, soilName) in [
            ("wheat", "farmland"), ("carrots", "farmland"), ("potatoes", "farmland"),
            ("beetroots", "farmland"), ("pitcher_crop[age=0]", "farmland"), ("nether_wart", "soul sand"), ("sweet_berry_bush", "dirt or farmland"),
            ("oak_sapling[stage=1]", "dirt or farmland"), ("dandelion", "dirt or farmland"), ("sunflower", "dirt or farmland"),
            ("pumpkin_stem", "farmland"), ("melon_stem", "farmland"), ("torchflower_crop", "farmland"),
            ("dead_bush", "terracotta"), ("wither_rose", "Nether soil"),
        ] {
            let input = try SurfacePlacement.addingPairs(
                to: RegionEdit(selection: BlockSelection(point, point), state: BlockCatalog.resolve(name), cells: [point]))
            let edits = try EditProposal.edit(input, label: "Paint crop", brush: true).validatedEdits()
            for prepareOnly in [true, false] {
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit(edits, label: "Paint crop")
                    } else {
                        _ = try await document.edit(edits, label: "Paint crop", id: UUID())
                    }
                    XCTFail("Saved a crop on stone")
                } catch { XCTAssertTrue(error.localizedDescription.contains(soilName)) }
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, initialHistory.entries.count)
                _ = try await document.save()
                XCTAssertEqual(try bytes(world), saved)
            }
        }
        let reopened = try XCTUnwrap(AnvilReader(world: world).read(point.column))
        XCTAssertEqual(reopened.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), .air)
        XCTAssertEqual(try bytes(original), originalBytes)
    }

    private func bytes(_ world: URL) throws -> [String: Data] {
        try Dictionary(
            uniqueKeysWithValues: ["level.dat", "provenance.json", "region/r.0.0.mca", "region/r.1.0.mca"].map {
                ($0, try Data(contentsOf: world.appendingPathComponent($0)))
            })
    }
}
