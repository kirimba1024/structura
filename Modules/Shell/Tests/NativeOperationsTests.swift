import Analysis
import Assets
import Batch
import Formats
import ImageIO
import MapsCore
import Meshing
import ModelIO
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class NativeOperationsTests: XCTestCase {
    func testBatchAnalyzeRetainsTheCompleteReport() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("input.nbt")
        let output = folder.appendingPathComponent("report.json")
        let value = shell()
        try StructureFormat.write(value, to: input)
        let original = try Data(contentsOf: input)
        _ = try await NativeBatch.run(BatchRequest(["analyze", "--input", input.path, "--output", output.path]))
        let actual = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? NSDictionary)
        let expected =
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(SelectionAnalysis.report(value, path: input.lastPathComponent))) as? NSDictionary
        XCTAssertEqual(actual, expected)
        let structure = try XCTUnwrap(actual["structure"] as? [String: Any])
        let spatial = try XCTUnwrap(actual["spatial"] as? [String: Any])
        XCTAssertGreaterThan(try XCTUnwrap(structure["compression_ratio"] as? Double), 0)
        XCTAssertEqual(structure["mirror_symmetry_x"] as? Double, 1)
        XCTAssertNotNil(spatial["aesthetics"])
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testBatchTrimAndCleanupKeepJavaMetadataAndAlternatePalettes() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let air = BlockState.air
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(4, 1, 1), palette: [air, stone], indices: [0, 1, 1, 0], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail("Invalid fixture root") }
        fields["Foreign"] = .long(9_007_199_254_740_993)
        fields["author"] = .string("Builder")
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, [.list(type: 10, [air.nbt, stone.nbt]), .list(type: 10, [air.nbt, dirt.nbt])])
        let input = folder.appendingPathComponent("variants.nbt")
        try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true).write(to: input)
        let original = try Data(contentsOf: input)
        for command in ["trim", "cleanup"] {
            let output = folder.appendingPathComponent(command + ".nbt")
            _ = try await NativeBatch.run(BatchRequest([command, "--input", input.path, "--output", output.path]))
            let saved = try StructureSource(file: output)
            XCTAssertEqual(saved.root["Foreign"], fields["Foreign"])
            XCTAssertEqual(saved.root["author"], fields["author"])
            XCTAssertEqual(saved.root["palettes"]?.items.count, 2)
            XCTAssertEqual(saved.clipboard.size, SIMD3(2, 1, 1))
            XCTAssertEqual(try StructureSource(file: output, paletteIndex: 1).clipboard.state(.zero), dirt)
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    func testBatchTrimKeepsAllLitematicRegionsAndForeignMetadataWhenNoEdgeIsRemoved() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let unit = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var fields) = try LitematicFormat.root(unit), case .compound(var left)? = fields["Regions"]?["Selection"],
            case .compound(var metadata)? = fields["Metadata"]
        else { return XCTFail("Invalid fixture root") }
        left["ForeignRegion"] = .short(73)
        var right = left
        right["Position"] = .compound(["x": .int(1), "y": .int(0), "z": .int(0)])
        fields["Regions"] = .compound(["Left wing": .compound(left), "Right wing": .compound(right)])
        fields["ForeignRoot"] = .long(99)
        metadata["CustomMeta"] = .byte(7)
        metadata["Name"] = .string("Project")
        metadata["Author"] = .string("Builder")
        fields["Metadata"] = .compound(metadata)
        let input = folder.appendingPathComponent("regions.litematic")
        let output = folder.appendingPathComponent("trimmed.litematic")
        try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true).write(to: input)
        let original = try Data(contentsOf: input)
        _ = try await NativeBatch.run(BatchRequest(["trim", "--input", input.path, "--output", output.path]))
        let saved = try StructureSource(file: output)
        XCTAssertEqual(saved.root["Regions"], fields["Regions"])
        XCTAssertEqual(saved.root["ForeignRoot"], fields["ForeignRoot"])
        for key in ["CustomMeta", "Name", "Author"] { XCTAssertEqual(saved.root["Metadata"]?[key], metadata[key]) }
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testEntityOnlySelectionsExportTexturedModelsAndRejectVOX() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let face: [[Float]] = [[0, 0, 0, 0, 0], [1, 0, 0, 1, 0], [1, 1, 0, 1, 1], [0, 1, 0, 0, 1]]
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: ["pig": AtlasTile(origin: .zero, size: SIMD2(repeating: 1))])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "1.21.1", creatures: ["pig": CreatureModel(layer: "PIG", texture: "pig")],
            models: ["PIG": [face]], blocks: [:], bakedBlocks: [:], properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:], objects: objects)
        let pig: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 2, 1), palette: [.air], indices: [.max, .max], objects: [], entities: [pig])
        for format in ["glb", "obj", "usdz", "stl"] {
            let output = folder.appendingPathComponent("Pig." + format)
            let result = try ModelExport.write(value, materials: materials, to: output, strict: false, replacing: false)
            XCTAssertTrue(result.files.contains(output))
            XCTAssertGreaterThan(try Data(contentsOf: output).count, 84)
            if ["obj", "usdz"].contains(format) { XCTAssertGreaterThan(MDLAsset(url: output).count, 0) }
        }
        let output = folder.appendingPathComponent("Pig.vox")
        XCTAssertThrowsError(try ModelExport.write(value, materials: materials, to: output, strict: false, replacing: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func shell() -> BlockClipboard {
        var indices = [UInt32](repeating: 1, count: 125)
        for y in 1...3 { for z in 1...3 { for x in 1...3 { indices[x + z * 5 + y * 25] = 0 } } }
        return BlockClipboard(dataVersion: 3955, size: SIMD3(5, 5, 5), palette: [BlockState.air, stone], indices: indices, objects: [])
    }
    func testConnectivityRoomsLeaksAndMorphology() throws {
        let shell = shell()
        let report = try SpatialAnalysis.report(shell)
        XCTAssertEqual(report.occupiedCells, 98)
        XCTAssertEqual(report.enclosedAirVolumes, [27])
        XCTAssertEqual(report.connectedComponents, 1)
        var indices = shell.indices
        indices[2 + 2 * 5] = BlockClipboard.omitted
        let leak = BlockClipboard(dataVersion: 3955, size: shell.size, palette: shell.palette, indices: indices, objects: [])
        XCTAssertEqual(try SpatialAnalysis.report(leak).enclosedAirVolumes, [])
        let expanded = try SpatialAnalysis.morphology(shell, radius: 1, dilate: true, material: stone)
        XCTAssertEqual(try SpatialAnalysis.report(expanded).enclosedAirVolumes, [1])
        let shrunk = try SpatialAnalysis.morphology(shell, radius: 1, dilate: false, material: stone)
        XCTAssertEqual(try SpatialAnalysis.report(shrunk).occupiedCells, 0)
        XCTAssertEqual(try SpatialAnalysis.morphology(shell, radius: 1, dilate: false, material: .air).indices, shrunk.indices)
        XCTAssertThrowsError(try SpatialAnalysis.morphology(shell, radius: 1, dilate: true, material: .air))
        XCTAssertThrowsError(try SpatialAnalysis.morphology(shell, radius: 0, dilate: false, material: .air))
        let distances = try SpatialAnalysis.signedDistance(shell)
        XCTAssertEqual(distances[0], -1)
        XCTAssertEqual(distances[62], 2)
        XCTAssertEqual(try SpatialAnalysis.morphology(leak, radius: 2, dilate: true, material: stone).indices[12], BlockClipboard.omitted)
    }
    func testLitematicPackedStatesSignedRegionsAndMetadata() throws {
        let palette = (0..<19).map { BlockState(name: "test:block_\($0)", properties: [:]) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(7, 3, 5), palette: palette, indices: (0..<105).map { UInt32($0 % 19) }, objects: [])
        let root = try LitematicFormat.root(value)
        let restored = try LitematicFormat.read(root)
        for i in value.indices.indices { XCTAssertEqual(restored.palette[Int(restored.indices[i])], value.palette[Int(value.indices[i])]) }
        guard case .compound(var fields) = root, case .compound(var regions)? = fields["Regions"], case .compound(var region)? = regions["Selection"] else {
            return XCTFail()
        }
        region["Size"] = .compound(["x": .int(-7), "y": .int(3), "z": .int(-5)])
        region["Position"] = .compound(["x": .int(9), "y": .int(2), "z": .int(8)])
        region["PendingBlockTicks"] = .list(type: 10, [.compound(["custom": .long(9)])])
        regions["Selection"] = .compound(region)
        fields["Regions"] = .compound(regions)
        fields["custom"] = .byte(3)
        let signed = NBT.compound(fields)
        let updated = try LitematicFormat.updating(signed, with: value)
        XCTAssertEqual(updated["Regions"]?["Selection"]?["Position"], region["Position"])
        XCTAssertEqual(updated["Regions"]?["Selection"]?["PendingBlockTicks"], region["PendingBlockTicks"])
        XCTAssertEqual(updated["custom"], .byte(3))
        XCTAssertEqual(try LitematicFormat.read(updated).size, value.size)
        regions["Duplicate"] = .compound(region)
        fields["Regions"] = .compound(regions)
        XCTAssertThrowsError(try LitematicFormat.read(.compound(fields)))
        XCTAssertEqual(try LitematicFormat.read(.compound(fields), region: "Selection").size, value.size)
    }
    func testSpongeOneVersionAndStrictConversionPreserveExistingOutput() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.schem")
        let output = folder.appendingPathComponent("target.nbt")
        guard case .compound(var root) = try StructureFormat.root(shell(), spongeVersion: 1) else { return XCTFail() }
        root["DataVersion"] = nil
        root["Metadata"] = .compound(["Author": .string("Kept")])
        try StructureFormat.writeRoot(.compound(root), to: input)
        XCTAssertThrowsError(try StructureFormat.read(input))
        XCTAssertEqual(try StructureFormat.read(.compound(root), sourceDataVersion: 1343).dataVersion, 1343)
        let copy = folder.appendingPathComponent("copy.schem")
        _ = try StructureConversion.convert(input, to: copy)
        let restored = try StructureFormat.decode(Data(contentsOf: copy), format: .nbt)
        XCTAssertEqual(restored, .compound(root))
        try Data([1, 2, 3]).write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input, to: output, sourceDataVersion: 1343))
        XCTAssertEqual(try Data(contentsOf: output), Data([1, 2, 3]))
    }
    func testModelExportWritesTheChosenFormatOnly() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 90, 60, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        func export(_ name: String, strict: Bool = false, replacing: Bool = false) throws -> ModelExportResult {
            try ModelExport.write(value, materials: materials, to: folder.appendingPathComponent(name), strict: strict, replacing: replacing)
        }
        let usdz = try export("Stone.usdz")
        XCTAssertEqual(usdz.files.map(\.lastPathComponent), ["Stone.usdz"])
        XCTAssertEqual(usdz.warnings, ["Simplified block models: \(TerrainPacket.unverifiedLightingIssue), minecraft:stone"])
        XCTAssertThrowsError(try export("Strict.usdz", strict: true)) { XCTAssertTrue($0.localizedDescription.contains("approximate")) }
        let package = try ZipArchive(url: folder.appendingPathComponent("Stone.usdz"))
        XCTAssertNotNil(try package.read(FileManager.default.isExecutableFile(atPath: "/usr/bin/usdcat") ? "model.usdc" : "model.usda"))
        XCTAssertNotNil(try package.read("texture-0.png"))
        XCTAssertGreaterThan(MDLAsset(url: folder.appendingPathComponent("Stone.usdz")).count, 0)

        let obj = try export("My stone.obj")
        let companions = ModelExport.Companions(folder.appendingPathComponent("My stone.obj"))
        XCTAssertEqual(obj.files.map(\.lastPathComponent), [companions.textures.lastPathComponent, companions.materials.lastPathComponent, "My stone.obj"])
        XCTAssertTrue(
            try String(contentsOf: folder.appendingPathComponent("My stone.obj"), encoding: .utf8).contains(
                "mtllib " + companions.materials.lastPathComponent + "\n"))
        XCTAssertTrue(
            try String(contentsOf: companions.materials, encoding: .utf8).contains("map_Kd " + companions.textures.lastPathComponent + "/texture-0.png\n"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: companions.textures.appendingPathComponent("texture-0.png").path))
        let imported = MDLAsset(url: folder.appendingPathComponent("My stone.obj"))
        XCTAssertGreaterThan(imported.count, 0)
        imported.loadTextures()
        let meshes = imported.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }
        XCTAssertTrue(
            meshes.contains { mesh in
                (mesh.submeshes as? [MDLSubmesh] ?? []).contains { part in
                    (part.material?.properties(with: .baseColor) ?? []).contains { $0.textureSamplerValue?.texture != nil }
                }
            })
        XCTAssertThrowsError(try export("My stone.obj"))
        XCTAssertNoThrow(try export("My stone.obj", replacing: true))
        try Data("notes".utf8).write(to: companions.textures.appendingPathComponent("notes.txt"))
        XCTAssertThrowsError(try export("My stone.obj", replacing: true)) { XCTAssertTrue($0.localizedDescription.contains("holds other files")) }

        _ = try export("Stone.glb")
        let glb = try Data(contentsOf: folder.appendingPathComponent("Stone.glb"))
        func integer(_ offset: Int) -> Int { (0..<4).reduce(0) { $0 | Int(glb[offset + $1]) << ($1 * 8) } }
        XCTAssertEqual(integer(0), 0x4654_6c67)
        XCTAssertEqual(integer(8), glb.count)
        let length = integer(12)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: glb.subdata(in: 20..<(20 + length))) as? [String: Any])
        XCTAssertEqual((json["meshes"] as? [[String: Any]])?.count, 1)

        XCTAssertNotNil(try export("Stone.stl").loss)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Stone.stl")).count, 84 + 12 * 50)
        XCTAssertThrowsError(try export("Stone.vox", strict: true))
        XCTAssertNotNil(try export("Stone.vox").loss)
        XCTAssertTrue(try Data(contentsOf: folder.appendingPathComponent("Stone.vox")).starts(with: Data("VOX ".utf8)))
        XCTAssertThrowsError(try export("Stone.png"))
        let empty = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState.air], indices: [0], objects: [])
        XCTAssertThrowsError(try ModelExport.write(empty, materials: materials, to: folder.appendingPathComponent("Air.glb"), strict: true, replacing: false))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(
            names,
            [
                "My stone.obj", companions.textures.lastPathComponent, companions.materials.lastPathComponent, "Stone.glb", "Stone.stl", "Stone.usdz",
                "Stone.vox",
            ].sorted())
        XCTAssertThrowsError(try BatchRequest(["publish", "--input", "a.nbt", "--output", "b"]))
        XCTAssertThrowsError(try BatchRequest(["export", "--input", "a.nbt", "--output", "b.glb", "--formats", "complete"]))
    }
    func testUSDZEnlargesPixelTexturesWhileOBJAndGLBKeepNativeImages() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let colors: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 128], [0, 0, 255, 255], [0, 0, 0, 0]]
        let pixels = (0..<256).flatMap { colors[($0 % 16 + ($0 / 16) * 3) % colors.count] }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: pixels)], layers: ["stone": 0])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        func export(_ format: String) throws -> URL {
            let file = folder.appendingPathComponent("Pixels." + format)
            _ = try ModelExport.write(value, materials: materials, to: file, strict: false, replacing: false)
            return file
        }
        func check(_ data: Data, scale: Int) throws {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let actual = try XCTUnwrap(TexturePixel.rgba(image))
            XCTAssertEqual(image.width, 16 * scale)
            XCTAssertEqual(image.height, 16 * scale)
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let offset = (x / scale + y / scale * 16) * 4
                    let target = (x + y * image.width) * 4
                    guard actual[target..<target + 4].elementsEqual(pixels[offset..<offset + 4]) else { return XCTFail("Different pixel at \(x), \(y)") }
                }
            }
        }
        let usdz = try export("usdz")
        let archive = try ZipArchive(url: usdz)
        try check(XCTUnwrap(archive.read("texture-0.png")), scale: 16)
        XCTAssertGreaterThan(MDLAsset(url: usdz).count, 0)
        let obj = try export("obj")
        try check(Data(contentsOf: ModelExport.Companions(obj).textures.appendingPathComponent("texture-0.png")), scale: 1)
        let glb = try Data(contentsOf: export("glb"))
        func integer(_ offset: Int) -> Int { (0..<4).reduce(0) { $0 | Int(glb[offset + $1]) << ($1 * 8) } }
        let length = integer(12)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: glb.subdata(in: 20..<20 + length)) as? [String: Any])
        let images = try XCTUnwrap(json["images"] as? [[String: Any]])
        let views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
        let view = views[try XCTUnwrap(images.first?["bufferView"] as? Int)]
        let offset = 28 + length + (view["byteOffset"] as? Int ?? 0)
        try check(glb.subdata(in: offset..<offset + (try XCTUnwrap(view["byteLength"] as? Int))), scale: 1)
        let sampler = try XCTUnwrap((json["samplers"] as? [[String: Int]])?.first)
        XCTAssertEqual(sampler["magFilter"], 9728)
        XCTAssertEqual(sampler["minFilter"], 9728)
    }

    func testBatchEditsCopyAndLeavesInputUnchanged() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("filled.nbt")
        try StructureFormat.write(shell(), to: input)
        let before = try Data(contentsOf: input)
        let request = try BatchRequest(["fill", "--input", input.path, "--output", output.path, "--selection", "1,1,1:3,3,3", "--block", "glass"])
        _ = try await NativeBatch.run(request)
        XCTAssertEqual(try StructureFormat.read(output).state(BlockPosition(x: 2, y: 2, z: 2))?.name, "minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    func testBatchAnalysisCountsEnclosedAirAndActiveLightWithoutChangingSource() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("source.nbt")
        let output = directory.appendingPathComponent("analysis.json")
        try StructureFormat.write(AnalysisFixture(modules: 1).value, to: input)
        let before = try Data(contentsOf: input)
        _ = try await NativeBatch.run(BatchRequest(["analyze", "--input", input.path, "--output", output.path]))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        let structure = try XCTUnwrap(json["structure"] as? [String: Any])
        let spatial = try XCTUnwrap(json["spatial"] as? [String: Any])
        XCTAssertEqual(structure["room_count"] as? Int, 1)
        XCTAssertEqual(structure["room_sizes"] as? [Int], [27])
        XCTAssertEqual(spatial["enclosedAirVolumes"] as? [Int], [27])
        XCTAssertEqual(structure["light_source_count"] as? Int, 1)
        XCTAssertEqual(structure["natural_terrain_fraction"] as? Double, 0)
        XCTAssertEqual(try Data(contentsOf: input), before)
    }
}
