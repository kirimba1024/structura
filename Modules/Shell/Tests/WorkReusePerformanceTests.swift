import Assets
import Concurrency
import Document
import Editing
import Inspection
import Meshing
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorkReusePerformanceTests: XCTestCase {
    func testSelectionFreshnessWithManyRetainedColumns() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for count in [1,64,4096] {
            var view = DocumentView()
            for index in 0..<count {
                let address = ColumnAddress(x: index,z: 0)
                view.pageDigests[address] = [0:Data([1]),1:Data([2])]
                if index % 8 == 0 { view.entityDigests[address] = Data([3]) }
            }
            let captured = view,point = BlockPosition(x: 1,y: 1,z: 1),selection = BlockSelection(point,point)
            let expected = DocumentDependencies(columns: [point.column:DocumentColumnVersion(pages: [0:Data([1])],entities: Data([3]))],extent: nil)
            let fixture = Data("selection-freshness-v1: \(count) retained columns; sections 0/1; entities every eighth; 128 single-cell signatures".utf8)
            try await benchmark.measure("selection-freshness-\(count)",fixture: fixture,units: 128,budget: 10_000,viewport: "none-cpu-publication",
                operation: { (0..<128).map { _ in captured.dependencies(in: selection) } },verify: { results in
                    XCTAssertEqual(results,Array(repeating: expected,count: 128))
                })
        }
        var sparse = DocumentView()
        let address = ColumnAddress(x: 0,z: 0)
        sparse.pageDigests[address] = [0:Data([1])]
        let region = BlockSelection(.zero,BlockPosition(x: 1023,y: 1,z: 1023)),captured = sparse
        let expected = DocumentDependencies(columns: [address:DocumentColumnVersion(pages: [0:Data([1])])],extent: nil)
        try await benchmark.measure("selection-freshness-wide-sparse",fixture: Data("selection-freshness-v1: 4096-column extent; one retained page; 128 signatures".utf8),
            units: 128,budget: 10_000,viewport: "none-cpu-publication",
            operation: { (0..<128).map { _ in captured.dependencies(in: region) } },verify: { results in
                XCTAssertEqual(results,Array(repeating: expected,count: 128))
            })
    }

    func testPickingWithRetainedEdits() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let dirt = BlockState(name: "minecraft:dirt",properties: [:])
        for count in [1,16,64] {
            let sources = Dictionary(uniqueKeysWithValues: (0..<count).map { index in
                let address = ColumnAddress(x: index,z: 0)
                let column = ChunkColumn(address: address,dataVersion: 3955,
                    sections: [0:SectionPage(y: 0,palette: [stone],indices: Array(repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0)
                return (address,DocumentSource(column: column,digest: Data([UInt8(index)])))
            })
            let document = WorldDocument(world: URL(fileURLWithPath: "/tmp/structura-picking-measurement")) { sources[$0] }
            for index in 0..<count {
                let point = BlockPosition(x: index*16+1,y: 1,z: 1)
                _ = try await document.fill(BlockSelection(point,point),with: dirt,id: UUID())
            }
            let revision = await document.status().revision
            let ray = BlockRay(origin: SIMD3(2.5,20,2.5),direction: SIMD3(0,-1,0))
            let fixture = Data("picking-retained-v1: \(count) stone columns; one dirt cell per column; 128 identical downward block rays".utf8)
            try await benchmark.measure("picking-retained-\(count)",fixture: fixture,units: 128,budget: 10_000,viewport: "none-cpu-publication",
                operation: {
                    var results: [InspectionTarget] = []
                    for _ in 0..<128 { results.append(try await InspectionTarget.read(ray,document: document,entities: false)) }
                    return results
                },verify: { results in
                    XCTAssertEqual(results.count,128)
                    for result in results {
                        XCTAssertEqual(result.revision,revision)
                        guard case .block(let hit)? = result.target else { XCTFail("Expected an exact block hit"); continue }
                        XCTAssertEqual(hit.position,BlockPosition(x: 2,y: 15,z: 2))
                        XCTAssertEqual(result.column?.sections[0]?.state(1,1,1),dirt)
                    }
                })
        }
    }

    func testExactPreviewForTallSelection() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let size = SIMD3(16,256,16)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let dirt = BlockState(name: "minecraft:dirt",properties: [:])
        let value = BlockClipboard(dataVersion: 3955,size: size,palette: [stone],indices: Array(repeating: 0,count: 65_536),objects: [])
        let columns = try ClipboardColumns.build(value)
        let materials = MaterialLibrary(textures: ["stone","dirt"].map { TexturePixels(name: $0,rgba: Array(repeating: 255,count: 1024)) },
            layers: ["stone":0,"dirt":1])
        let edit = RegionEdit(selection: value.selection(at: .zero),state: dirt)
        let pool = WorkPool(name: "Measured exact preview",count: 1)
        let fixture = Data("exact-preview-v1: 16x256x16 stone -> dirt; full selection; boundary repair".utf8)+materials.fingerprint
        try await benchmark.measure("preview-tall-65536",fixture: fixture,units: 65_536,budget: 30_000,viewport: "none-cpu-publication",
            operation: { try await pool.runCancellable { check in try EditPreview.build([edit],columns: columns,materials: materials,check: check) } },
            verify: { geometry in
                XCTAssertEqual(geometry.changedCells,65_536)
                XCTAssertEqual(geometry.replacedBlocks.count,65_536)
                XCTAssertEqual(Set(geometry.replacedBlocks).count,65_536)
                XCTAssertTrue(geometry.replacedBlocks.allSatisfy { edit.selection.contains($0) })
                XCTAssertEqual(ScenarioFixture.surfaceArea(geometry.vertices),16_896,accuracy: 0.01)
                XCTAssertTrue(geometry.replacedEntities.isEmpty)
            })
    }

    func testEnvelopeLayers() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let pool = WorkPool(name: "Measured envelope",count: 1)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        for side in [16,32,48] {
            let cells = side*side*side
            let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: side),palette: [stone],indices: Array(repeating: 0,count: cells),objects: [])
            let fixture = Data("envelope-layers-v1: \(side) cubed stone; default closing, aura, cavern and ground clipping".utf8)
            var counts: [String:Int] = [:]
            try await benchmark.measure("envelope-layers-\(side)",fixture: fixture,units: cells,budget: 30_000,viewport: "none-cpu-publication",
                operation: { try await pool.runCancellable { check in try StructureEnvelope.compute(value,check: check) } },
                verify: { result in
                    let result = try XCTUnwrap(result)
                    XCTAssertEqual(result.envelope.count,result.size.x*result.size.y*result.size.z)
                    XCTAssertEqual(result.aura.count,result.envelope.count)
                    XCTAssertEqual(result.cavern.count,result.envelope.count)
                    for i in result.envelope.indices {
                        XCTAssertFalse(result.aura[i] && result.envelope[i])
                        XCTAssertFalse(result.cavern[i] && (result.envelope[i] || result.aura[i]))
                    }
                    counts = ["envelope":result.envelope.filter { $0 }.count,"aura":result.aura.filter { $0 }.count,
                        "cavern":result.cavern.filter { $0 }.count,"padded_side":side+result.offset.x*2]
                    XCTAssertEqual(counts["envelope"],cells)
                },counters: { counts })
        }
    }
}
