import Document
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

final class CatalogRotationTests: XCTestCase {
    func testEveryCatalogBlockAndPropertyValueSurvivesTwoFullTurnsOnEveryRepresentableAxis() throws {
        let catalog = try BlockCatalog.shared.get()
        var checked = 0
        var rejected = 0
        for id in catalog.blocks.keys.sorted() {
            let definition = try XCTUnwrap(catalog.blocks[id])
            var states = [try catalog.state(id)]
            for key in definition.properties.keys.sorted() {
                for value in definition.properties[key] ?? [] {
                    var properties = definition.defaults
                    properties[key] = value
                    states.append(BlockState(name: id, properties: properties))
                }
            }
            for state in Set(states) {
                for axis in BlockAxis.allCases {
                    var rotated = state
                    for turn in 1...8 {
                        do { rotated = try BlockTransform(axis: axis, mirror: false).state(rotated, allowed: definition.properties.mapValues(Set.init)) } catch
                        {
                            if axis == .y { XCTFail("Horizontal rotation rejected \(state.identifier): \(error)") }
                            XCTAssertTrue(
                                error.localizedDescription.contains("support") || error.localizedDescription.contains("cannot"),
                                "\(state.identifier) \(axis): \(error)")
                            rejected += 1
                            break
                        }
                        for (key, value) in rotated.properties {
                            XCTAssertTrue(definition.properties[key]?.contains(value) == true, "Invalid state after turn \(turn): \(rotated.identifier)")
                        }
                        if turn % 4 == 0 { XCTAssertEqual(rotated, state, "\(state.identifier), axis \(axis), turn \(turn)") }
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(catalog.blocks.count, 1000)
        XCTAssertGreaterThan(checked, 0)
        print("CATALOG_ROTATION blocks=\(catalog.blocks.count) accepted_turns=\(checked) unrepresentable_orbits=\(rejected)")
    }

    func testRandomArraysContainTheEntireCatalogAndRestoreCellsAndTypedNBTAfterFullTurns() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        for seed: UInt64 in [17, 901, 20_261_011, 49188] {
            let states = randomStates(catalog, seed: seed)
            XCTAssertEqual(Set(states.map(\.name)), Set(catalog.blocks.keys))
            for axis in BlockAxis.allCases {
                let supported = states.filter { representable($0, axis: axis, allowed: allowed[$0.name] ?? [:]) }
                XCTAssertFalse(supported.isEmpty)
                let original = array(supported, version: catalog.dataVersion, seed: seed)
                var rotated = original
                for turn in 1...8 {
                    rotated = try rotated.transformed(BlockTransform(axis: axis, mirror: false), allowed: allowed)
                    XCTAssertEqual(rotated.indices.count, original.indices.count)
                    XCTAssertEqual(rotated.objects.count, original.objects.count)
                    if turn % 4 == 0 { assertSame(rotated, original, message: "Seed \(seed), axis \(axis), turn \(turn)") }
                }
                let mixed = array(states, version: catalog.dataVersion, seed: seed)
                if supported.count != states.count {
                    XCTAssertThrowsError(try mixed.transformed(BlockTransform(axis: axis, mirror: false), allowed: allowed))
                }
            }
        }
    }

    @MainActor func testRandomCatalogArraysReplaceGPUPreviewAndModelWhileEarlierFramesAreInFlight() async throws {
        let catalog = try BlockCatalog.shared.get()
        let materials = try TestResources.materials()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let sceneTargets = try (0..<2).map { _ in try XCTUnwrap(device.makeTexture(descriptor: descriptor)) }
        let modelTargets = try (0..<2).map { _ in try XCTUnwrap(device.makeTexture(descriptor: descriptor)) }
        let errors = Mutex([String]())
        var revision: UInt64 = 0
        for seed: UInt64 in [17, 49188] {
            let states = randomStates(catalog, seed: seed)
            for axis in BlockAxis.allCases {
                let original = array(
                    states.filter { representable($0, axis: axis, allowed: allowed[$0.name] ?? [:]) }, version: catalog.dataVersion, seed: seed)
                var rotated = original
                for turn in 0..<8 {
                    let done = expectation(description: "GPU catalog seed \(seed), \(axis), turn \(turn)")
                    done.expectedFulfillmentCount = 4
                    for slot in 0..<2 {
                        rotated = try rotated.transformed(BlockTransform(axis: axis, mirror: false), allowed: allowed)
                        let model = try SelectionModel.build(rotated, materials: materials)
                        XCTAssertGreaterThan(model.faces, 0)
                        let eye = model.center + SIMD3(1, 0.8, -1) * model.radius * 2
                        let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: simd_normalize(model.center - eye), aspect: 1, inputAt: nil)
                        revision += 1
                        try await renderer.setModel(model, revision: revision)
                        let vertices =
                            model.opaque + model.translucent
                            + model.overlays.map { vertex in
                                PreviewVertex(position: vertex.position, texture: vertex.texture + SIMD4(0, 0, 0, 4), color: vertex.color)
                            }
                        let preview = try await renderer.preparePreview(PreviewGeometry(vertices: vertices, origin: .zero, changedCells: rotated.indices.count))
                        await renderer.draw(DrawableFrame(texture: sceneTargets[slot], camera: camera, preview: preview)) { _, error in
                            if let error { errors.withLock { $0.append(error) } }
                            done.fulfill()
                        }
                        await renderer.drawModel(ModelFrame(texture: modelTargets[slot], eye: eye, center: model.center, aspect: 1, animatedTextures: false)) {
                            done.fulfill()
                        }
                    }
                    await fulfillment(of: [done], timeout: 30)
                    if (turn + 1) % 2 == 0 { assertSame(rotated, original, message: "GPU seed \(seed), \(axis), turn \((turn+1)*2)") }
                }
            }
        }
        await renderer.finish()
        XCTAssertEqual(errors.withLock { $0 }, [])
        let reportData = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: reportData) as? [String: Any])
        XCTAssertNil(report["capture_or_gpu_error"] as? String)
        XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
    }

    @MainActor func testMixedSelectionTiltsWithValidStatesAndUndoRestoresTheOriginal() async throws {
        let catalog = try BlockCatalog.shared.get()
        let states = [
            try catalog.state("minecraft:oak_log"),
            BlockState(name: "minecraft:oak_stairs", properties: ["facing": "east", "half": "bottom", "shape": "outer_left", "waterlogged": "false"]),
        ]
        var indices = [UInt32](repeating: 0, count: 12)
        indices[5] = 1
        let original = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(2, 3, 2), palette: states, indices: indices, objects: [])
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        try StructureFormat.write(original, to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing, fixture.session.details)
        editing.select(original.selection(at: .zero))
        editing.setApplyImmediately(false)
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.rotationAxes, BlockAxis.all)
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.rotationAxes, BlockAxis.all)
        editing.blockTransform.rotate(around: .x, quarters: 1, from: editing.blockTransform.rotation, in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        let tilted = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message)
        XCTAssertNil(editing.previewFailure)
        XCTAssertEqual(tilted.clipboard.size, SIMD3(2, 2, 3))
        XCTAssertEqual(tilted.clipboard.palette.first { $0.name == "minecraft:oak_log" }?.properties["axis"], "z")
        for state in tilted.clipboard.palette {
            let definition = try XCTUnwrap(catalog.blocks[state.name])
            for (key, value) in state.properties { XCTAssertTrue(definition.properties[key]?.contains(value) == true, state.identifier) }
        }
        let unchanged = try await editing.document.readSelection(SelectionRequest(selection: original.selection(at: .zero)))
        assertSame(unchanged.value, original, message: "A preview modified the document")
        let initialStatus = await editing.document.status()
        XCTAssertFalse(initialStatus.canUndo)
        editing.apply()
        await editing.waitForAction()
        let changedStatus = await editing.document.status()
        XCTAssertTrue(changedStatus.canUndo, editing.statusModel.message)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: original.selection(at: .zero)))
        assertSame(undone.value, original, message: "Undo lost blocks or NBT")
        await fixture.session.shutdown()
    }

    private func randomStates(_ catalog: BlockCatalog, seed: UInt64) -> [BlockState] {
        var random = RotationRandom(seed: seed)
        return catalog.blocks.keys.sorted().map { id in
            let definition = catalog.blocks[id]!
            var properties = definition.defaults
            for key in definition.properties.keys.sorted() {
                let values = definition.properties[key]!
                properties[key] = values[random.index(values.count)]
            }
            return BlockState(name: id, properties: properties)
        }
    }

    private func representable(_ state: BlockState, axis: BlockAxis, allowed: [String: Set<String>]) -> Bool {
        var state = state
        do {
            for _ in 0..<4 { state = try BlockTransform(axis: axis, mirror: false).state(state, allowed: allowed) }
            return true
        } catch { return false }
    }

    private func array(_ states: [BlockState], version: Int, seed: UInt64, depth: Int = 3) -> BlockClipboard {
        let size = SIMD3(37, (states.count + 37 * depth - 1) / (37 * depth), depth)
        let palette = states.contains(.air) ? states : states + [.air]
        let air = UInt32(palette.firstIndex(of: .air)!)
        var random = RotationRandom(seed: seed)
        var indices = (0..<size.x * size.y * size.z).map { $0 < states.count ? UInt32($0) : air }
        for i in stride(from: indices.count - 1, through: 1, by: -1) { indices.swapAt(i, random.index(i + 1)) }
        let objects = stride(from: 0, to: indices.count, by: 17).map { index in
            let point = BlockPosition(x: index % size.x, y: index / (size.x * size.z), z: index / size.x % size.z)
            return BlockEntity(
                position: point,
                data: .compound([
                    "id": .string("minecraft:chest"), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                    "Custom": .long(Int64(index)), "Items": .list(type: 10, []),
                ]))
        }
        return BlockClipboard(dataVersion: version, size: size, palette: palette, indices: indices, objects: objects)
    }

    private func assertSame(_ actual: BlockClipboard, _ expected: BlockClipboard, message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.size, expected.size, message, file: file, line: line)
        XCTAssertEqual(actual.indices.map { actual.palette[Int($0)] }, expected.indices.map { expected.palette[Int($0)] }, message, file: file, line: line)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: actual.objects.map { ($0.position, $0.data) }),
            Dictionary(uniqueKeysWithValues: expected.objects.map { ($0.position, $0.data) }), message, file: file, line: line)
        XCTAssertEqual(actual.entities, expected.entities, message, file: file, line: line)
    }
}

private struct RotationRandom {
    var seed: UInt64
    mutating func index(_ count: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 32) % UInt64(count))
    }
}
