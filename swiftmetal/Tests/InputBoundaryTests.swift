import XCTest
@testable import Structura

final class InputBoundaryTests: XCTestCase {
    func testBatchSelectionRejectsExtraMissingAndInvalidCoordinateFields() throws {
        for selection in ["0,invalid,1,2:1,1,2","0,,1,2:1,1,2","0,0,0,0:1,1,1","0,0:1,1,1","0,0,0:1,1,nan"] {
            XCTAssertThrowsError(try BatchRequest(["fill","--input","source","--output","target","--selection",selection]),selection)
        }
        let valid = try BatchRequest(["fill","--input","source","--output","target","--selection","-1,0,2:1,1,3"])
        XCTAssertEqual(valid.selection?.lower,BlockPosition(x: -1,y: 0,z: 2))
    }

    func testImageDimensionsRejectOverflowBeforeAllocatingAnImage() {
        for (width,height) in [(Int.max,1),(1,Int.max),(Int.max,Int.max),(0,1),(-1,1)] {
            XCTAssertNil(PixelImage.rgba(Data(),width: width,height: height))
            XCTAssertThrowsError(try ExportImages.png([],width: width,height: height))
        }
        XCTAssertNotNil(PixelImage.rgba(Data([255,0,0,255]),width: 1,height: 1))
    }

    func testDraftRejectsInvalidBoundsAddressesAndBiomeIndicesBeforeRendering() throws {
        let world = "/tmp/structura-invalid-draft",address = ColumnAddress(x: 0,z: 0)
        var bounds = DocumentArchive(world: world,initialBounds: BlockSelection(BlockPosition(x: Int.min,y: 0,z: 0),BlockPosition.zero))
        XCTAssertThrowsError(try WorldDocument.rebuild(&bounds,world: world,initialBounds: nil))
        var addresses = DocumentArchive(world: world,sources: [ColumnAddress(x: Int.max,z: 0):Data()])
        XCTAssertThrowsError(try WorldDocument.rebuild(&addresses,world: world,initialBounds: nil))
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,biomes: [0:BiomePage(palette: ["minecraft:plains"],indices: [1])])
        var biome = DocumentArchive(world: world,sources: [address:Data()],baselines: [address:column])
        XCTAssertThrowsError(try WorldDocument.rebuild(&biome,world: world,initialBounds: nil))
    }

    func testLegacyAddressesAndOffsetsRejectIntegerExtremes() throws {
        for extreme in [Int.min,Int.max] {
            XCTAssertThrowsError(try LegacySection.point(0,address: [extreme,0,0]))
            XCTAssertThrowsError(try LegacySection.translated([1,0,0],by: [extreme,0,0]))
        }
        XCTAssertThrowsError(try LegacySection.point(4096,address: [0,0,0]))
        XCTAssertThrowsError(try LegacySection.translated([30_000_000,0,0],by: [1,0,0]))
        XCTAssertEqual(try LegacySection.translated([-1,2,3],by: [2,-3,4]),[1,-1,7])
    }

    func testLegacyDraftRejectsAnUnrepresentableSourceOrigin() throws {
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [BlockState.air],indices: [0],objects: [])
        let root = try StructureFormat.root(clipboard,spongeVersion: nil)
        XCTAssertThrowsError(try LegacyDraftImport.recovered(root,record: ["origin":[Int.min,0,0]],patch: ["cells":[],"entities":[:]]))
    }

    func testInvalidRegionFileCoordinatesCannotCrashCatalog() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world),before = try reader.mapCatalog()
        for name in ["r.\(Int.min).0.mca","r.0.\(Int.min).mca","r.\(Int.max).0.mca"] {
            try Data(count: 8192).write(to: world.appendingPathComponent("region/"+name))
        }
        XCTAssertEqual(try reader.mapCatalog(),before)
    }

    func testLitematicRejectsIntegerExtremesBeforeAbsoluteValue() {
        func vector(_ x: Int64) -> NBT { .compound(["x":.long(x),"y":.int(1),"z":.int(1)]) }
        for field in ["Size","Position"] {
            for extreme in [Int64.min,Int64.max] {
                var region: [String: NBT] = ["Size":vector(1),"Position":vector(0)]
                region[field] = vector(extreme)
                let root: NBT = .compound(["Version":.int(6),"MinecraftDataVersion":.int(3955),"Regions":.compound(["Bad":.compound(region)])])
                XCTAssertThrowsError(try LitematicFormat.regions(root))
            }
        }
    }

    @MainActor func testExtremeSelectionInputIsRejectedWithoutChangingSelection() throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world)) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(BlockPosition(x: Int.min,y: 0,z: 0),second: false)
        XCTAssertNil(editing.selection)
        XCTAssertTrue(editing.statusModel.message.contains("supported world range"))
    }

    func testWorldSizedSelectionCanBeDescribedAndRejectedWithoutOverflow() throws {
        let area = BlockSelection(BlockPosition(x: -30_000_000,y: -2048,z: -30_000_000),BlockPosition(x: 30_000_000,y: 2047,z: 30_000_000))
        try area.validateRange()
        XCTAssertEqual(area.volume,Int.max)
        XCTAssertTrue(area.description.contains("more than"))
        XCTAssertThrowsError(try area.validateEdit())
        XCTAssertThrowsError(try area.validateDocument())
    }
}
