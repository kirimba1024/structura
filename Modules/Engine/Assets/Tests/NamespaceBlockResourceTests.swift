import Assets
import CoreGraphics
import Formats
import Foundation
import ImageIO
import Meshing
import TestSupport
import WorldModel
import XCTest

final class NamespaceBlockResourceTests: XCTestCase {
    func testBrokenBlockPixelsAndMetadataUseTheSameFallbackAcrossTheWholeResourceLoad() throws {
        let path = "assets/minecraft/textures/block/stone.png"
        for brokenMetadata in [false, true] {
            let files =
                brokenMetadata
                ? [(path, try png([20, 40, 60, 255])), (path + ".mcmeta", Data("{".utf8))]
                : [(path, Data("broken png".utf8))]
            let pack = try archive(files)
            defer { try? FileManager.default.removeItem(at: pack) }
            let materials = try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [pack])
            XCTAssertEqual(materials.layers["stone"], 0)
            XCTAssertNotEqual(materials.layers["dirt"], 0)
            XCTAssertEqual(materials.resourceIssues.filter { $0.contains(path) }.count, 1)
            let icon = try XCTUnwrap(materials.objects?.atlas.icon("block/stone"))
            XCTAssertEqual(icon.pixels, materials.textures[0].rgba)
            XCTAssertNotNil(materials.objects?.atlas.icon("block/dirt"))
        }
    }

    func testObjectSourcePixelsShareOneBudgetAndAnimationChecksCancellationBetweenFrames() throws {
        let image = try png([20, 40, 60, 255])
        let archive = try TestResources.archive([
            ("assets/example/textures/block/one.png", image), ("assets/example/textures/block/two.png", image),
        ])
        XCTAssertThrowsError(try ObjectAtlas.load(archive, sourceByteBudget: TexturePixels.byteCount)) {
            XCTAssertTrue($0.localizedDescription.contains("budget"))
        }
        let atlas = try ObjectAtlas.load(archive, sourceByteBudget: 2 * TexturePixels.byteCount)
        XCTAssertNotNil(atlas.tiles["example:block/one"])
        XCTAssertNotNil(atlas.tiles["example:block/two"])
        var checks = 0
        XCTAssertThrowsError(
            try BlockTextureLoader.load(
                png([20, 40, 60, 255], frames: 2), metadata: Data(#"{"animation":{}}"#.utf8), name: "test", base: 0,
                check: {
                    checks += 1
                    if checks == 3 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 3)
    }

    func testInheritedModelsNestedStatesAndTextureNamesStayInTheirNamespace() throws {
        let pack = try fixture()
        defer { try? FileManager.default.removeItem(at: pack) }
        let materials = try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [pack])
        let foreign = BlockState(name: "example:stone", properties: [:])
        let vanilla = BlockState(name: "minecraft:stone", properties: [:])
        XCTAssertNotEqual(materials.layers["example:stone"], materials.layers["stone"])
        XCTAssertEqual(materials.material(foreign).faces.first, materials.layers["example:stone"])
        for name in ["example:stone", "example:machine/casing"] {
            let state = BlockState(name: name, properties: [:])
            let block = RenderBlock(state: state, materials: materials)
            XCTAssertNil(block.fallback)
            XCTAssertFalse(block.approximate)
            let mesh = try SurfaceMesh.build(clipboard(state), materials: materials)
            XCTAssertEqual(mesh.bounds?.upper.y, 0.5)
            XCTAssertEqual(try ResourceTextureNames.block(state, materials: materials), ["example:block/stone"])
            let image = try OrthographicRaster.tile(mesh, materials: materials, projection: .top, side: 16)
            XCTAssertEqual(Array(image.pixels.prefix(4)), [0, 255, 0, 255])
        }
        XCTAssertEqual(try ResourceTextureNames.block(vanilla, materials: materials), ["minecraft:block/stone"])
        let borrowed = BlockState(name: "example:borrowed", properties: [:])
        XCTAssertEqual(try ResourceTextureNames.block(borrowed, materials: materials), ["minecraft:block/stone"])
        let missing = BlockState(name: "example:missing", properties: [:])
        let model = try XCTUnwrap(materials.models?.groups(for: missing)?.first?.choices.first?.model)
        XCTAssertTrue(model.missing)
        XCTAssertTrue(model.faces.allSatisfy { $0.texture == 0 })
        XCTAssertTrue(try ResourceTextureNames.block(missing, materials: materials).isEmpty)
    }

    func testPackPrecedenceAndAnimationKeepVanillaLayersAndInvalidateMaterials() throws {
        let pack = try fixture()
        let override = try archive([("assets/example/textures/block/stone.png", png([0, 0, 255, 255]))])
        defer { for path in [pack, override] { try? FileManager.default.removeItem(at: path) } }
        let before = try Data(contentsOf: pack)
        let first = try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [pack])
        let second = try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [pack, override])
        XCTAssertNotEqual(first.fingerprint, second.fingerprint)
        for (materials, color) in [(first, [UInt8(0), 255, 0, 255]), (second, [UInt8(0), 0, 255, 255])] {
            let layer = Int(try XCTUnwrap(materials.layers["example:stone"]))
            XCTAssertEqual(Array(materials.textures[layer].rgba.prefix(4)), color)
            let vanilla = Int(try XCTUnwrap(materials.layers["stone"]))
            XCTAssertEqual(Array(materials.textures[vanilla].rgba.prefix(4)), [255, 0, 0, 255])
            let base = Int(try XCTUnwrap(materials.layers["example:flow"]))
            let animation = try XCTUnwrap(materials.animations.first { $0.base == base })
            XCTAssertEqual(animation.frames, [base, base + 1])
            XCTAssertEqual(animation.durations, [2, 2])
        }
        XCTAssertEqual(try Data(contentsOf: pack), before)
    }

    func testAllNamespacesShareTheInitialAndAnimatedTextureCapacity() throws {
        let many = try archive((0..<MaterialLibrary.textureLayerLimit).map { ("assets/example/textures/block/\($0).png", Data()) })
        defer { try? FileManager.default.removeItem(at: many) }
        XCTAssertThrowsError(try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [many])) {
            XCTAssertTrue($0.localizedDescription.contains("initial texture-array capacity"))
        }
        let strip = try png([255, 255, 255, 255], frames: 1024)
        let animated = try archive([
            ("assets/example/textures/block/a.png", strip), ("assets/example/textures/block/b.png", strip),
            ("assets/example/textures/block/a.png.mcmeta", Data(#"{"animation":{}}"#.utf8)),
            ("assets/example/textures/block/b.png.mcmeta", Data(#"{"animation":{}}"#.utf8)),
        ])
        defer { try? FileManager.default.removeItem(at: animated) }
        XCTAssertThrowsError(try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: [animated])) {
            XCTAssertTrue($0.localizedDescription.contains("Animated textures exceed"))
        }
    }

    func testMeasureLocalResourceLoadWithNamespacedPack() throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_NAMESPACE_MEASUREMENTS"] else { throw XCTSkip("Explicit Release measurement") }
        let pack = try fixture()
        defer { try? FileManager.default.removeItem(at: pack) }
        var rows: [[String: Any]] = []
        for packs in [[URL](), [pack]] {
            var samples: [Double] = []
            var layers = 0
            for _ in 0..<3 {
                let start = ProcessInfo.processInfo.systemUptime
                let materials = try MaterialLibrary.load(from: MinecraftClient.jar("1.21.1"), packs: packs)
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                layers = materials.textures.count
            }
            rows.append(["packs": packs.count, "milliseconds": samples, "texture_layers": layers])
        }
        let report: [String: Any] = [
            "scope": "Local 1.21.1 resource load; three descriptive samples per case; no document I/O, window or GPU", "samples": rows,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
    }

    private func clipboard(_ state: BlockState) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [])
    }

    private func fixture() throws -> URL {
        let base = ##"{"textures":{"face":"#surface"},"elements":[{"from":[0,0,0],"to":[16,8,16],"faces":{"up":{"texture":"#face"}}}]}"##
        let child = #"{"parent":"foundation:block/base","textures":{"surface":"example:block/stone"}}"#
        let files: [(String, Data)] = [
            ("assets/foundation/models/block/base.json", Data(base.utf8)),
            ("assets/example/models/block/child.json", Data(child.utf8)),
            ("assets/example/models/block/borrowed.json", Data(#"{"parent":"example:block/child","textures":{"surface":"minecraft:block/stone"}}"#.utf8)),
            ("assets/example/models/block/missing.json", Data(#"{"parent":"example:block/child","textures":{"surface":"absent:block/stone"}}"#.utf8)),
            ("assets/example/blockstates/stone.json", Data(#"{"variants":{"":{"model":"example:block/child"}}}"#.utf8)),
            ("assets/example/blockstates/machine/casing.json", Data(#"{"variants":{"":{"model":"example:block/child"}}}"#.utf8)),
            ("assets/example/blockstates/borrowed.json", Data(#"{"variants":{"":{"model":"example:block/borrowed"}}}"#.utf8)),
            ("assets/example/blockstates/missing.json", Data(#"{"variants":{"":{"model":"example:block/missing"}}}"#.utf8)),
            ("assets/minecraft/textures/block/stone.png", try png([255, 0, 0, 255])),
            ("assets/example/textures/block/stone.png", try png([0, 255, 0, 255])),
            ("assets/example/textures/block/flow.png", try png([0, 255, 0, 255], frames: 2)),
            ("assets/example/textures/block/flow.png.mcmeta", Data(#"{"animation":{"frametime":2}}"#.utf8)),
        ]
        return try archive(files)
    }

    private func archive(_ files: [(String, Data)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("structura-namespace-\(UUID().uuidString).zip")
        try TestResources.archive(files).data.write(to: url)
        return url
    }

    private func png(_ color: [UInt8], frames: Int = 1) throws -> Data {
        let bytes = Data(Array(repeating: color, count: 256 * frames).flatMap { $0 })
        let image = try XCTUnwrap(PixelImage.rgba(bytes, width: 16, height: 16 * frames))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
