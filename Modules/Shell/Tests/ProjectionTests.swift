import Analysis
import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ProjectionTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let grass = BlockState(name: "minecraft:grass_block", properties: ["snowy": "false"])

    func testOneBlockUsesSixTexturedFacesWithoutDiagnosticLayers() throws {
        let names = ["grass_block_top", "grass_block_side", "dirt"]
        let textures = names.enumerated().map { i, name in
            TexturePixels(name: name, rgba: Array(repeating: [UInt8(70 + i * 60), UInt8(90 + i * 30), UInt8(120 - i * 30), 255], count: 256).flatMap { $0 })
        }
        let materials = MaterialLibrary(
            textures: textures, layers: Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, UInt16($0.offset)) }))
        let origin = BlockPosition(x: 0, y: 64, z: 0)
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [grass], indices: [0], objects: [])
        let sheet = try SelectionProjections.render(
            block, origin: origin, materials: materials, coloring: .families, layers: [.ground, .envelope, .aura, .cavern])
        XCTAssertEqual(sheet.views.count, 6)
        XCTAssertTrue(sheet.views.allSatisfy { $0.pixelsPerBlock == 16 && $0.pixels.count == 1024 })
        XCTAssertNil(sheet.groundY)
        XCTAssertNil(sheet.cavernRadius)
        XCTAssertNotEqual(sheet.views[0].pixels, sheet.views[1].pixels)
        XCTAssertNotEqual(sheet.views[0].pixels, sheet.views[3].pixels)
        XCTAssertTrue(
            [1, 2, 4, 5].allSatisfy { side in stride(from: 3, to: sheet.views[side].pixels.count, by: 4).allSatisfy { sheet.views[side].pixels[$0] == 255 } })
    }

    func testMorphologyMatchesScipy() throws {
        let size = SIMD3(7, 7, 7)
        var mask = [Bool](repeating: false, count: 343)
        for y in 2..<5 { for z in 2..<5 { for x in 2..<5 { mask[x + z * 7 + y * 49] = true } } }
        mask[3 + 3 * 7 + 3 * 49] = false
        XCTAssertEqual(try VoxelMorphology.dilated(mask, size: size, radius: 1.5).filter { $0 }.count, 117)
        XCTAssertEqual(try VoxelMorphology.eroded(mask, size: size, radius: 1).filter { $0 }.count, 0)
        XCTAssertEqual(try VoxelMorphology.filledHoles(mask, size: size).filter { $0 }.count, 27)
        XCTAssertEqual(try VoxelMorphology.closed(mask, size: size, radius: 1.5).filter { $0 }.count, 27)
        let distances = try VoxelMorphology.squaredDistances(to: mask, size: size)
        XCTAssertEqual([distances[0], distances[3 * 7 + 3 * 49], distances[342]], [12, 4, 12])
        var ring = [Bool](repeating: false, count: 81)
        for z in 2..<7 { for x in 2..<7 where !(3..<6).contains(x) || !(3..<6).contains(z) { ring[x + z * 9] = true } }
        XCTAssertEqual(try VoxelMorphology.filledHoles(ring, size: SIMD3(9, 1, 9), axes: [0, 2]).filter { $0 }.count, 25)
        XCTAssertEqual(try VoxelMorphology.filledHoles(ring, size: SIMD3(9, 1, 9)).filter { $0 }.count, 16)
    }

    func testCanonicalEnvelopesProtectRoomsWithoutCapturedLandscapeOrVegetation() throws {
        let root = try TestResources.repositoryURL("")
        let cases = [
            (
                name: "Water/[AManofKent]Fishingboat.nbt", room: BlockPosition(x: 8, y: 2, z: 21),
                chest: BlockPosition(x: 4, y: 2, z: 2), landscape: "minecraft:water", plants: [String]()
            ),
            (
                name: "Village/MedivalTown/Stone/[Jdog18]BlueWolfInn.nbt", room: BlockPosition(x: 13, y: 4, z: 12),
                chest: BlockPosition(x: 7, y: 4, z: 16), landscape: "minecraft:dirt",
                plants: ["minecraft:short_grass", "minecraft:poppy", "minecraft:dandelion"]
            ),
        ]
        for fixture in cases {
            let file = root.appendingPathComponent("fixtures/schematics-structpro/" + fixture.name)
            guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Canonical structures are not checked out") }
            let original = try Data(contentsOf: file)
            let value = try StructureFormat.read(file)
            XCTAssertEqual(value.state(fixture.room), .air, fixture.name)
            XCTAssertEqual(value.state(fixture.chest)?.name, "minecraft:chest", fixture.name)
            XCTAssertEqual(value.state(.zero)?.name, fixture.landscape, fixture.name)
            let result = try XCTUnwrap(StructureEnvelope.compute(value))
            func contains(_ point: BlockPosition) -> Bool {
                let local = SIMD3(point.x, point.y, point.z) &+ result.offset
                return result.envelope[local.x + local.z * result.size.x + local.y * result.size.x * result.size.z]
            }
            XCTAssertTrue(contains(fixture.room), fixture.name)
            XCTAssertTrue(contains(fixture.chest), fixture.name)
            XCTAssertFalse(contains(.zero), fixture.name)
            XCTAssertTrue(result.envelope.indices.allSatisfy { !(result.envelope[$0] && result.aura[$0]) })
            XCTAssertTrue(result.envelope.indices.allSatisfy { !(result.envelope[$0] && result.cavern[$0]) })
            XCTAssertTrue(result.aura.indices.allSatisfy { !(result.aura[$0] && result.cavern[$0]) })
            if !fixture.plants.isEmpty {
                let plants = Set(fixture.plants)
                XCTAssertEqual(value.indices.filter { $0 != BlockClipboard.omitted && plants.contains(value.palette[Int($0)].name) }.count, 150)
                let air = UInt32(try XCTUnwrap(value.palette.firstIndex(of: .air)))
                let indices = value.indices.map { index in
                    index != BlockClipboard.omitted && plants.contains(value.palette[Int(index)].name) ? air : index
                }
                let withoutPlants = BlockClipboard(
                    dataVersion: value.dataVersion, size: value.size, palette: value.palette,
                    indices: indices, objects: value.objects, entities: value.entities)
                let cleared = try XCTUnwrap(StructureEnvelope.compute(withoutPlants))
                XCTAssertEqual(cleared.size, result.size)
                XCTAssertEqual(cleared.offset, result.offset)
                XCTAssertEqual(cleared.envelope, result.envelope)
                XCTAssertEqual(cleared.aura, result.aura)
                XCTAssertEqual(cleared.cavern, result.cavern)
                XCTAssertEqual(cleared.groundY, result.groundY)
                XCTAssertEqual(cleared.cavernRadius, result.cavernRadius)
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    }

    func testSixSidesFollowTheMapOrientation() throws {
        let origin = BlockPosition(x: 10, y: 64, z: 20)
        var indices = [UInt32](repeating: 0, count: 24)
        indices[0] = 1
        indices[2 + 3 * 3 + 1 * 12] = 2
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 2, 4), palette: [BlockState.air, stone, BlockState(name: "minecraft:glass", properties: [:])], indices: indices,
            objects: [])
        let sheet = try SelectionProjections.render(value, origin: origin, materials: nil, coloring: .families, layers: [])
        XCTAssertEqual(sheet.views.map(\.geometry.projection), [.top, .north, .east, .bottom, .south, .west])
        XCTAssertEqual(sheet.views.map { [$0.geometry.width, $0.geometry.height] }, [[3, 4], [3, 2], [4, 2], [3, 4], [3, 2], [4, 2]])
        let top = sheet.views[0]
        let north = sheet.views[1]
        XCTAssertEqual(top.block(x: 0, y: 0), origin)
        XCTAssertEqual(top.block(x: 2, y: 3), BlockPosition(x: 12, y: 65, z: 23))
        XCTAssertEqual(north.block(x: 0, y: 1), origin)
        XCTAssertNil(north.block(x: 1, y: 1))
        XCTAssertEqual(Array(top.pixels[0..<4]), [143, 149, 157, 255])
        XCTAssertEqual(Array(top.pixels[(2 + 3 * 3) * 4..<(2 + 3 * 3) * 4 + 3]), [104, 188, 205])
        XCTAssertEqual(Array(top.pixels[4..<7]), [236, 234, 222])
        XCTAssertNil(sheet.groundY)
        XCTAssertNil(sheet.cavernRadius)
    }

    func testSixSidesAndVolumeMeshesUseTheAcceptedMaskColorsAndOpacities() throws {
        let origin = BlockPosition(x: 0, y: 70, z: 0)
        let indices = (0..<27).map { UInt32($0 < 9 ? 1 : 0) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 3, 3), palette: [stone, grass], indices: indices, objects: [])
        let sheet = try SelectionProjections.render(value, origin: origin, materials: nil, coloring: .families, layers: [.envelope, .aura, .cavern, .ground])
        XCTAssertEqual(sheet.cavernRadius, 3)
        XCTAssertEqual(sheet.groundY, 70)
        let top = sheet.views[0]
        let north = sheet.views[1]
        XCTAssertEqual([top.geometry.width, top.geometry.height, north.geometry.width, north.geometry.height], [15, 15, 15, 9])
        XCTAssertEqual(top.block(x: 6, y: 6), BlockPosition(x: 0, y: 72, z: 0))
        func pixel(_ view: ProjectionView, _ x: Int, _ y: Int) -> [UInt8] {
            Array(view.pixels[(x + y * view.geometry.width) * 4..<(x + y * view.geometry.width) * 4 + 3])
        }
        XCTAssertEqual(pixel(top, 6, 6), [179, 67, 156])
        let covered = SIMD3<Double>(143, 149, 157) * 0.86 + SIMD3(88, 132, 235) * 0.14
        let haloed = covered * 0.78 + SIMD3(56, 192, 224) * 0.22
        let inner = haloed * 0.68 + SIMD3(224, 84, 196) * 0.32
        XCTAssertEqual(pixel(top, 7, 7), [UInt8(inner.x), UInt8(inner.y), UInt8(inner.z)])
        for (layer, color, opacity): (ProjectionLayers, SIMD3<Double>, Double) in [
            (.cavern, SIMD3(88, 132, 235), 0.14), (.aura, SIMD3(56, 192, 224), 0.22), (.envelope, SIMD3(224, 84, 196), 0.32),
        ] {
            let single = try SelectionProjections.render(
                value, origin: origin, materials: nil, coloring: .families, layers: layer, scope: .structure)
            let expected = SIMD3<Double>(143, 149, 157) * (1 - opacity) + color * opacity
            XCTAssertEqual(pixel(single.views[0], 7, 7), [UInt8(expected.x), UInt8(expected.y), UInt8(expected.z)])
            let part = try XCTUnwrap(single.volumeOverlay?.parts.first { $0.kind == UInt32(layer.rawValue) })
            for axis in 0..<3 { XCTAssertEqual(part.color[axis], Float(color[axis] / 255), accuracy: 0.000001) }
            XCTAssertEqual(part.color.w, Float(opacity), accuracy: 0.000001)
        }
        XCTAssertEqual(pixel(top, 0, 0), [236, 234, 222])
        XCTAssertEqual(pixel(north, 0, 8), [236, 234, 222])
        XCTAssertEqual(pixel(north, 2, 8), [236, 234, 222])
        XCTAssertNotEqual(pixel(north, 4, 6), [236, 234, 222])
    }

    func testGroundWithoutVolumesMatchesTheEnvelopeGroundLevel() throws {
        for state in [stone, grass, BlockState.air] {
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(4, 4, 4), palette: [state], indices: Array(repeating: 0, count: 64), objects: [])
            let envelope = try StructureEnvelope.compute(value)
            XCTAssertEqual(try StructureEnvelope.groundLevel(value), envelope?.groundY)
            let ground = try SelectionProjections.render(
                value, origin: BlockPosition(x: 10, y: 20, z: 30), materials: nil, coloring: .families, layers: .ground)
            XCTAssertEqual(ground.groundY, envelope.map { $0.groundY + 20 })
            XCTAssertNil(ground.cavernRadius)
            XCTAssertEqual(ground.views[0].geometry.width, 4)
        }
    }
}
