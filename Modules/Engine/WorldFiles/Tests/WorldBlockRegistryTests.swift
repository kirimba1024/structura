import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldBlockRegistryTests: XCTestCase {
    func testFutureCatalogBlocksFailBeforePreviewApplyOrWritingAnOlderWorld() async throws {
        for name in ["minecraft:crafter","minecraft:trial_spawner","minecraft:heavy_core"] {
            let fixture = try SaveWorldFixture(version: 3465); defer { fixture.remove() }
            let document = fixture.document(),state = try BlockCatalog.resolve(name)
            let point = SaveWorldFixture.point,edit = RegionEdit(selection: BlockSelection(point,point),state: state)
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca"),before = try Data(contentsOf: file)
            do { _ = try await document.prepareEdit([edit],label: "Fill"); XCTFail("Prepared a future block") }
            catch { XCTAssertTrue(error.localizedDescription.contains(name)); XCTAssertTrue(error.localizedDescription.contains("3465")) }
            do { _ = try await document.edit([edit],label: "Fill",id: UUID()); XCTFail("Applied a future block") }
            catch { XCTAssertTrue(error.localizedDescription.contains("export")) }
            let status = await document.status()
            XCTAssertEqual(status.revision,0); XCTAssertFalse(status.canUndo); XCTAssertFalse(status.isDirty)
            XCTAssertEqual(try Data(contentsOf: file),before)
            let column = try await document.column(SaveWorldFixture.first)
            XCTAssertEqual(column?.sections[0]?.state(1,1,1).name,"minecraft:stone")
        }
    }

    func testSupportedAndModBlocksRetainTheChunkVersionAndForeignDataAcrossSave() async throws {
        for name in ["minecraft:glass","example:machine"] {
            let fixture = try SaveWorldFixture(version: 3465); defer { fixture.remove() }
            let document = fixture.document(),point = SaveWorldFixture.point
            let state = BlockState(name: name,properties: name.hasPrefix("example:") ? ["mode":"foreign"] : [:])
            _ = try await document.fill(BlockSelection(point,point),with: state,id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try fixture.root()["DataVersion"],.int(3465))
            XCTAssertEqual(try fixture.root()["test:root"],fixture.original[SaveWorldFixture.first]?["test:root"])
            XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1),state)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second),fixture.original[SaveWorldFixture.second])
            _ = try await document.undo(id: UUID()); _ = try await document.save()
            XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1).name,"minecraft:stone")
        }
    }

    func testAnUnsupportedNameAlreadyInThePaletteCannotBeCopiedIntoAnotherCell() throws {
        let state = BlockState(name: "minecraft:heavy_core",properties: [:])
        var indices = [UInt16](repeating: 0,count: 4096); indices[0] = 1
        let page = SectionPage(y: 0,palette: [.air,state],indices: indices)
        let column = ChunkColumn(address: .init(x: 0,z: 0),dataVersion: 3465,sections: [0:page],sourceBytes: 0,fingerprint: 0)
        let names = try JavaBlockRegistry.names(dataVersion: column.dataVersion)
        let point = BlockPosition(x: 1,y: 0,z: 0)
        XCTAssertThrowsError(try BlockFill.changes(in: column,edit: RegionEdit(selection: BlockSelection(point,point),state: state),blockNames: names))
        let changed = try XCTUnwrap(BlockFill.changes(in: column,edit: RegionEdit(selection: BlockSelection(point,point),state: .init(name: "minecraft:stone",properties: [:])),blockNames: names).first)
        XCTAssertEqual(changed.page.state(0,0,0),state)
        XCTAssertEqual(changed.changedCells,[1])
    }

    func testCurrentWorldAllowsCurrentNamesAndMixedVersionEditIsAtomic() async throws {
        let fixture = try SaveWorldFixture(version: 3955); defer { fixture.remove() }
        let document = fixture.document(),point = SaveWorldFixture.point,state = try BlockCatalog.resolve("minecraft:heavy_core")
        _ = try await document.fill(BlockSelection(point,point),with: state,id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1),state)
        let old = try SaveWorldFixture(version: 3465); defer { old.remove() }
        var second = try SaveWorldFixture.fields(old.root(SaveWorldFixture.second)); second["DataVersion"] = .int(3955)
        try AnvilWriter.write([SaveWorldFixture.second:NBTWriter.encode(.compound(second))],to: old.world.appendingPathComponent("region"))
        let mixed = old.document()
        let selection = BlockSelection(.init(x: 15,y: 1,z: 1),.init(x: 16,y: 1,z: 1))
        do { _ = try await mixed.fill(selection,with: state,id: UUID()); XCTFail("Accepted a mixed-version future block") }
        catch { XCTAssertTrue(error.localizedDescription.contains("3465")) }
        let status = await mixed.status()
        XCTAssertEqual(status.revision,0); XCTAssertFalse(status.isDirty)
    }
}
