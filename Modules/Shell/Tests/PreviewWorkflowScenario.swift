import Analysis
import Assets
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class PreviewWorkflowScenario {
    let fixture: ScenarioFixture
    let projections: ProjectionSession
    let value: BlockClipboard
    let data: Data
    private let materials: MaterialLibrary

    init(height: Int) async throws {
        fixture = try ScenarioFixture(size: SIMD3(16, height, 16))
        let textures = [("stone", [UInt8(40), 80, 120, 255]), ("dirt", [UInt8(200), 100, 50, 255])].map { name, pixel in
            TexturePixels(name: name, rgba: Array(repeating: pixel, count: 256).flatMap { $0 })
        }
        materials = MaterialLibrary(textures: textures, layers: ["stone": 0, "dirt": 1])
        var indices = [UInt32](repeating: 0, count: fixture.value.indices.count)
        indices[0] = 1
        indices[indices.count - 1] = 1
        value = BlockClipboard(
            dataVersion: 3955, size: fixture.value.size,
            palette: [BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:dirt", properties: [:])], indices: indices, objects: [])
        data = try NBTWriter.encode(StructureFormat.root(value, spongeVersion: nil)) + materials.fingerprint
        projections = ProjectionSession(document: try await fixture.document())
        projections.materials = materials
        projections.layers = []
        projections.coloring = .blocks
        projections.mode = .sides
    }

    func build() async throws -> ProjectionSheet {
        projections.showVirtual(value)
        await projections.waitUntilIdle()
        return try XCTUnwrap(projections.sheet, projections.status)
    }

    func verify(_ sheet: ProjectionSheet) {
        let height = value.size.y
        XCTAssertEqual(sheet.views.map(\.geometry.projection), [.top, .north, .east, .bottom, .south, .west])
        XCTAssertEqual(
            sheet.views.map { [$0.geometry.width, $0.geometry.height] }, [[16, 16], [16, height], [16, height], [16, 16], [16, height], [16, height]])
        for (index, view) in sheet.views.enumerated() {
            XCTAssertEqual(view.pixelsPerBlock, 1)
            XCTAssertEqual(view.depths, Array(repeating: 0, count: view.geometry.width * view.geometry.height))
            let marker = [255, (height - 1) * 16, 15, 0, 0, (height - 1) * 16 + 15][index]
            for pixel in view.depths.indices {
                let expected: [UInt8] = pixel == marker ? [200, 100, 50, 255] : [40, 80, 120, 255]
                XCTAssertEqual(Array(view.pixels[pixel * 4..<(pixel + 1) * 4]), expected)
            }
            let point = [0, 2, 4].contains(index) ? BlockPosition(x: 15, y: height - 1, z: 15) : .zero
            XCTAssertEqual(view.block(x: marker % 16, y: marker / 16), point)
        }
        XCTAssertNil(sheet.groundY)
        XCTAssertNil(sheet.cavernRadius)
        XCTAssertEqual(projections.images.count, 6)
    }

    func switchViews() async throws -> [ProjectionSheet] {
        var result: [ProjectionSheet] = []
        for _ in 0..<16 {
            projections.mode = .model
            await projections.waitUntilIdle()
            projections.mode = .sides
            await projections.waitUntilIdle()
            result.append(try XCTUnwrap(projections.sheet, projections.status))
        }
        return result
    }

    func finish() {
        projections.cancel()
        fixture.remove()
    }
}
