import XCTest
import ModelIO
@testable import Structura

final class NativeOperationsTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url,withIntermediateDirectories: true); return url
    }
    private func shell() -> BlockClipboard {
        var indices = [UInt32](repeating: 1,count: 125)
        for y in 1...3 { for z in 1...3 { for x in 1...3 { indices[x+z*5+y*25] = 0 } } }
        return BlockClipboard(dataVersion: 3955,size: SIMD3(5,5,5),palette: [BlockFill.air,stone],indices: indices,objects: [])
    }
    func testConnectivityRoomsLeaksAndMorphology() throws {
        let shell = shell(),report = try SpatialAnalysis.report(shell)
        XCTAssertEqual(report.occupiedCells,98); XCTAssertEqual(report.enclosedAirVolumes,[27]); XCTAssertEqual(report.connectedComponents,1)
        var indices = shell.indices; indices[2+2*5] = BlockClipboard.omitted
        let leak = BlockClipboard(dataVersion: 3955,size: shell.size,palette: shell.palette,indices: indices,objects: [])
        XCTAssertEqual(try SpatialAnalysis.report(leak).enclosedAirVolumes,[])
        let expanded = try SpatialAnalysis.morphology(shell,radius: 1,dilate: true,material: stone)
        XCTAssertEqual(try SpatialAnalysis.report(expanded).enclosedAirVolumes,[1])
        let shrunk = try SpatialAnalysis.morphology(shell,radius: 1,dilate: false,material: stone)
        XCTAssertEqual(try SpatialAnalysis.report(shrunk).occupiedCells,0)
        let distances = try SpatialAnalysis.signedDistance(shell)
        XCTAssertEqual(distances[0],-1); XCTAssertEqual(distances[62],2)
        XCTAssertEqual(try SpatialAnalysis.morphology(leak,radius: 2,dilate: true,material: stone).indices[12],BlockClipboard.omitted)
    }
    func testLitematicPackedStatesSignedRegionsAndMetadata() throws {
        let palette = (0..<19).map { BlockState(name: "test:block_\($0)",properties: [:]) }
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(7,3,5),palette: palette,indices: (0..<105).map { UInt32($0%19) },objects: [])
        let root = try LitematicFormat.root(value),restored = try LitematicFormat.read(root)
        for i in value.indices.indices { XCTAssertEqual(restored.palette[Int(restored.indices[i])],value.palette[Int(value.indices[i])]) }
        guard case .compound(var fields) = root,case .compound(var regions)? = fields["Regions"],case .compound(var region)? = regions["Selection"] else { return XCTFail() }
        region["Size"] = .compound(["x":.int(-7),"y":.int(3),"z":.int(-5)])
        region["Position"] = .compound(["x":.int(9),"y":.int(2),"z":.int(8)])
        region["PendingBlockTicks"] = .list(type: 10,[.compound(["custom":.long(9)])])
        regions["Selection"] = .compound(region); fields["Regions"] = .compound(regions); fields["custom"] = .byte(3)
        let signed = NBT.compound(fields),updated = try LitematicFormat.updating(signed,with: value)
        XCTAssertEqual(updated["Regions"]?["Selection"]?["Position"],region["Position"])
        XCTAssertEqual(updated["Regions"]?["Selection"]?["PendingBlockTicks"],region["PendingBlockTicks"])
        XCTAssertEqual(updated["custom"],.byte(3))
        XCTAssertEqual(try LitematicFormat.read(updated).size,value.size)
        regions["Duplicate"] = .compound(region); fields["Regions"] = .compound(regions)
        XCTAssertThrowsError(try LitematicFormat.read(.compound(fields)))
        XCTAssertEqual(try LitematicFormat.read(.compound(fields),region: "Selection").size,value.size)
    }
    func testSpongeOneVersionAndStrictConversionPreserveExistingOutput() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.schem"),output = folder.appendingPathComponent("target.nbt")
        guard case .compound(var root) = try StructureFormat.root(shell(),spongeVersion: 1) else { return XCTFail() }
        root["DataVersion"] = nil; root["Metadata"] = .compound(["Author":.string("Kept")])
        try StructureFormat.writeRoot(.compound(root),to: input)
        XCTAssertThrowsError(try StructureFormat.read(input))
        XCTAssertEqual(try StructureFormat.read(.compound(root),sourceDataVersion: 1343).dataVersion,1343)
        let copy = folder.appendingPathComponent("copy.schem")
        _ = try StructureConversion.convert(input,to: copy)
        let restored = try StructureFormat.decode(Data(contentsOf: copy),text: false)
        XCTAssertEqual(restored,.compound(root))
        try Data([1,2,3]).write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input,to: output,sourceDataVersion: 1343))
        XCTAssertEqual(try Data(contentsOf: output),Data([1,2,3]))
    }
    func testExportUsesNativeGeometryAndIndependentUSDReader() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("assets"),source = folder.appendingPathComponent("original.nbt")
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [stone],indices: [0],objects: [])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: [UInt8(180),90,60,255],count: 256).flatMap { $0 })],layers: ["stone":0])
        try StructureFormat.write(value,to: source)
        let original = try Data(contentsOf: source)
        let review = folder.appendingPathComponent("review")
        try NativeExport.package(value,materials: materials,to: review,original: source,strict: false)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: review.path).sorted(),
                       ["manifest.json","metrics.json","metrics.txt","original.nbt","projections.png","renders.png","structure.usdz"])
        try NativeExport.package(value,materials: materials,to: output,original: source,strict: false,set: .complete)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent("original.nbt")),original)
        XCTAssertEqual(try Data(contentsOf: source),original)
        let obj = MDLAsset(url: output.appendingPathComponent("model.obj")),usd = MDLAsset(url: output.appendingPathComponent("model.usda"))
        XCTAssertGreaterThan(obj.count,0); XCTAssertGreaterThan(usd.count,0)
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/usdcat") {
            let file = output.appendingPathComponent("model.usdc")
            XCTAssertTrue(try Data(contentsOf: file).starts(with: Data("PXR-USDC".utf8)))
            XCTAssertGreaterThan(MDLAsset(url: file).count,0)
        }
        let package = try ZipArchive(url: output.appendingPathComponent("structure.usdz"))
        let root = FileManager.default.isExecutableFile(atPath: "/usr/bin/usdcat") ? "model.usdc" : "model.usda"
        XCTAssertEqual(try package.read(root),try Data(contentsOf: output.appendingPathComponent(root)))
        for duplicate in ["model.usdz","four-views.png","model.gltf","model.bin","front.svg"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent(duplicate).path),duplicate)
        }
        let glb = try Data(contentsOf: output.appendingPathComponent("model.glb"))
        func integer(_ offset: Int) -> Int { (0..<4).reduce(0) { $0 | Int(glb[offset+$1]) << ($1*8) } }
        XCTAssertEqual(integer(0),0x46546c67); XCTAssertEqual(integer(8),glb.count)
        let length = integer(12),json = try XCTUnwrap(JSONSerialization.jsonObject(with: glb.subdata(in: 20..<(20+length))) as? [String: Any])
        XCTAssertEqual((json["meshes"] as? [[String: Any]])?.count,1)
        for view in OrthographicRaster.views {
            let data = try Data(contentsOf: output.appendingPathComponent(view+".png"))
            XCTAssertTrue(data.starts(with: [137,80,78,71,13,10,26,10]))
        }
        XCTAssertThrowsError(try NativeExport.package(value,materials: materials,to: output,strict: false))
    }
    func testBatchEditsCopyAndLeavesInputUnchanged() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("filled.nbt")
        try StructureFormat.write(shell(),to: input)
        let before = try Data(contentsOf: input)
        let request = try BatchRequest(["fill","--input",input.path,"--output",output.path,"--selection","1,1,1:3,3,3","--block","glass"])
        _ = try await NativeBatch.run(request)
        XCTAssertEqual(try StructureFormat.read(output).state(BlockPosition(x: 2,y: 2,z: 2))?.name,"minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: input),before)
    }
}
