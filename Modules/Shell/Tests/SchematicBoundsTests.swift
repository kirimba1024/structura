import Analysis
import AppKit
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SchematicBoundsTests: XCTestCase {
    func testVoxelEdgesUseExclusiveUpperFacesAndCameraRelativeCoordinates() throws {
        let local = BlockSelection(.init(x: -2, y: -1, z: -3), .init(x: 3, y: 4, z: 2))
        var reference: [SIMD4<Float>]?
        for offset in [SIMD3<Int>.zero, SIMD3(29_999_990, 0, -29_999_990)] {
            let bounds = BlockSelection(local.lower + offset, local.upper + offset)
            let camera = SIMD3<Double>(offset) + SIMD3(0.25, -0.75, 0.5)
            let points = GuideLines(chunks: false, sections: false, height: -64...319, structureBounds: bounds).vertices(camera: camera)
            XCTAssertEqual(points.count, 24)
            XCTAssertEqual(Set(points.map(\.w)).count, 1)
            for axis in 0..<3 {
                XCTAssertEqual(points.map { $0[axis] }.min(), Float(bounds.lower.vector[axis] - camera[axis]))
                XCTAssertEqual(points.map { $0[axis] }.max(), Float(bounds.upper.vector[axis] + 1 - camera[axis]))
            }
            if let reference { XCTAssertEqual(points, reference) } else { reference = points }
        }
    }

    func testExpansionCoversFacesEdgesAndCornersWithoutRepaintingTheCurrentEdges() throws {
        let bounds = BlockSelection(.zero, .init(x: 3, y: 3, z: 3))
        let base = GuideLines(chunks: false, sections: false, height: 0...15, structureBounds: bounds).vertices(camera: .zero)
        let currentKind = try XCTUnwrap(base.first?.w)
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 where x != 0 || y != 0 || z != 0 {
                    let point = BlockPosition(x: x < 0 ? -2 : x > 0 ? 5 : 1, y: y < 0 ? -2 : y > 0 ? 5 : 1, z: z < 0 ? -2 : z > 0 ? 5 : 1)
                    let expanded = bounds.union(BlockSelection(point, point))
                    let points = GuideLines(chunks: false, sections: false, height: 0...15, structureBounds: bounds, expansion: expanded).vertices(
                        camera: .zero)
                    XCTAssertEqual(points.filter { $0.w == currentKind }, base)
                    XCTAssertLessThanOrEqual(points.count, 72)
                    let extensionPoints = points.filter { $0.w != currentKind }
                    XCTAssertFalse(extensionPoints.isEmpty)
                    for index in stride(from: 0, to: extensionPoints.count, by: 2) {
                        let center = (extensionPoints[index] + extensionPoints[index + 1]) / 2
                        XCTAssertFalse((0..<3).allSatisfy { (Float(0)...Float(4)).contains(center[$0]) })
                    }
                }
            }
        }
        let unchanged = GuideLines(chunks: false, sections: false, height: 0...15, structureBounds: bounds, expansion: bounds).vertices(camera: .zero)
        XCTAssertEqual(unchanged, base)
    }

    func testGrowthMetadataExcludesNonGrowingEditsAndRemovals() throws {
        let outside = BlockSelection(.init(x: -5, y: 2, z: 8), .init(x: -4, y: 2, z: 9))
        var edit = RegionEdit(selection: outside, state: .init(name: "minecraft:stone", properties: [:]))
        XCTAssertNil(EditProposal.edit(edit).structureGrowth)
        edit = try edit.expandingStructure()
        XCTAssertEqual(EditProposal.edit(edit).structureGrowth, outside)
        let unchanged = RegionEdit(selection: .init(.zero, .zero), state: .air)
        let plan = try StampStrokePlan([unchanged, edit])
        XCTAssertEqual(plan.structureGrowth, outside)
        XCTAssertEqual(EditProposal.stamps(plan).structureGrowth, outside)
        XCTAssertNil(EditProposal.stamps(try StampStrokePlan([unchanged])).structureGrowth)
        XCTAssertNil(EditProposal.createColumns(outside).structureGrowth)
    }

    func testPaintHoverCancelApplyUndoRedoAndSaveKeepTheBoundaryWithTheDocument() async throws {
        for immediately in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let root = fixture.session
            let original = try Data(contentsOf: fixture.file)
            let source = try XCTUnwrap(root.editing)
            let sourceRevision = source.documentRevision
            source.clear()
            root.showIsolate()
            await root.workshop.waitUntilReady()
            let room = try XCTUnwrap(root.workshop.activeEditor)
            let editing = try XCTUnwrap(room.editing)
            let before = try XCTUnwrap(editing.documentBounds)
            let point = BlockPosition(x: before.upper.x + 2, y: before.upper.y + 2, z: before.upper.z + 2)
            let expected = before.union(BlockSelection(point, point))
            room.choosePointerTool(.paint)
            editing.brushModel.brushRadius = 0
            editing.brushModel.placeBlocks = true
            editing.brushModel.planeY = point.y
            editing.materialModel.blockIdentifier = "minecraft:gold_block"
            editing.setApplyImmediately(false)
            editing.hoverBrush(at: point)
            await editing.brushHoverWork.wait()
            XCTAssertEqual(editing.schematicExpansion, expected)
            XCTAssertEqual(editing.documentBounds, before)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            let viewport = MetalViewport(session: room)
            viewport.frame = CGRect(x: 0, y: 0, width: 512, height: 384)
            let texture = try SceneCapture.texture(in: room, width: 512, height: 384)
            let camera = CameraSnapshot(position: SIMD3(8, 6, -10), forward: simd_normalize(SIMD3<Float>(-6, -4, 12)), aspect: 4 / 3, inputAt: nil)
            func frame() -> DrawableFrame { viewport.sceneFrame(texture: texture, camera: camera) }
            XCTAssertEqual(frame().guides?.structureBounds, before)
            XCTAssertEqual(frame().guides?.expansion, expected)
            XCTAssertNil(frame().bounds)
            let ray = BlockRay(origin: point.vector + SIMD3(0.5, 10, 0.5), direction: SIMD3(0, -1, 0))
            func stroke() async {
                editing.beginStroke(ray)
                editing.releaseStroke(ray)
                await editing.waitForStroke()
                await editing.waitForAction()
            }
            await stroke()
            XCTAssertEqual(editing.documentBounds, before)
            XCTAssertEqual(frame().guides?.expansion, expected)
            editing.cancel()
            editing.hoverBrush(at: nil)
            await editing.previewWork.wait()
            XCTAssertEqual(frame().guides?.structureBounds, before)
            XCTAssertNil(frame().guides?.expansion)
            editing.setApplyImmediately(immediately)
            await stroke()
            if !immediately {
                XCTAssertEqual(editing.documentBounds, before)
                editing.apply()
                await editing.waitForAction()
            }
            XCTAssertNil(editing.previewFailure, editing.previewDetail)
            XCTAssertEqual(frame().guides?.structureBounds, expected)
            XCTAssertNil(frame().guides?.expansion)
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.entries.count, 1)
            editing.hoverBrush(at: nil)
            editing.undo()
            await editing.waitForAction()
            XCTAssertEqual(frame().guides?.structureBounds, before)
            editing.redo()
            await editing.waitForAction()
            XCTAssertEqual(frame().guides?.structureBounds, expected)
            let file = fixture.root.appendingPathComponent("boundary-\(immediately).nbt")
            try await editing.saveAccepted(destination: file)
            XCTAssertEqual(try StructureSource(file: file).bounds, expected)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(source.documentRevision, sourceRevision)
            await root.shutdown()
        }
    }

    func testBrushGrowthThroughAllSixFacesInBothModes() async throws {
        for immediately in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            fixture.session.editing?.clear()
            fixture.session.showIsolate()
            await fixture.session.workshop.waitUntilReady()
            let room = try XCTUnwrap(fixture.session.workshop.activeEditor)
            let editing = try XCTUnwrap(room.editing)
            let before = try XCTUnwrap(editing.documentBounds)
            room.choosePointerTool(.paint)
            editing.brushModel.brushRadius = 0
            editing.brushModel.placeBlocks = true
            editing.materialModel.blockIdentifier = "minecraft:stone"
            editing.setApplyImmediately(immediately)
            for axis in 0..<3 {
                for direction in [-1, 1] {
                    var coordinate = SIMD3(before.lower.x, before.lower.y, before.lower.z)
                    coordinate[axis] = direction < 0 ? coordinate[axis] - 2 : [before.upper.x, before.upper.y, before.upper.z][axis] + 2
                    let point = BlockPosition(x: coordinate.x, y: coordinate.y, z: coordinate.z)
                    let expected = before.union(BlockSelection(point, point))
                    editing.brushModel.planeY = point.y
                    editing.hoverBrush(at: point)
                    await editing.brushHoverWork.wait()
                    XCTAssertEqual(editing.schematicExpansion, expected)
                    XCTAssertEqual(editing.documentBounds, before)
                    let ray = BlockRay(origin: point.vector + SIMD3(0.5, 10, 0.5), direction: SIMD3(0, -1, 0))
                    editing.beginStroke(ray)
                    editing.releaseStroke(ray)
                    await editing.waitForStroke()
                    await editing.waitForAction()
                    if !immediately {
                        XCTAssertEqual(editing.documentBounds, before)
                        XCTAssertEqual(editing.schematicExpansion, expected)
                        editing.apply()
                        await editing.waitForAction()
                    }
                    XCTAssertEqual(editing.documentBounds, expected)
                    XCTAssertNil(editing.schematicExpansion)
                    let value = try await editing.document.readSelection(BlockSelection(point, point))
                    XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")
                    editing.hoverBrush(at: nil)
                    editing.undo()
                    await editing.waitForAction()
                    XCTAssertEqual(editing.documentBounds, before)
                    if editing.preview != nil {
                        XCTAssertEqual(editing.schematicExpansion, expected)
                        editing.cancel()
                        await editing.previewWork.wait()
                        XCTAssertNil(editing.preview)
                    }
                }
            }
            await fixture.session.shutdown()
        }
    }

    func testMixedSchematicKeepsItsBoundsAcrossSelectPaintAndErase() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:pig")
        defer { fixture.remove() }
        await fixture.open()
        let source = try XCTUnwrap(fixture.session.editing)
        source.select(try XCTUnwrap(source.documentBounds))
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let room = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let copied = try await editing.document.readSelection(bounds)
        XCTAssertFalse(copied.entities?.isEmpty ?? true)
        XCTAssertTrue(copied.indices.contains { $0 != BlockClipboard.omitted && !copied.palette[Int($0)].isAir })
        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 512, height: 384)
        let texture = try SceneCapture.texture(in: room, width: 512, height: 384)
        let camera = CameraSnapshot(position: SIMD3(20, 12, -10), forward: simd_normalize(SIMD3<Float>(-12, -10, 14)), aspect: 4 / 3, inputAt: nil)
        for tool: PointerTool in [.select, .paint, .erase] {
            room.choosePointerTool(tool)
            let frame = viewport.sceneFrame(texture: texture, camera: camera)
            XCTAssertEqual(frame.guides?.structureBounds, bounds)
            XCTAssertNil(frame.guides?.expansion)
            XCTAssertNil(frame.bounds)
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testBoundsAndExpansionHaveDistinctPixelsFromSelectionAndClearWithoutResidue() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: TestResources.java1211Materials(), openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 512, height: 384, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(9, 8, -12), forward: simd_normalize(SIMD3<Float>(-7, -6, 14)), aspect: 4 / 3, inputAt: nil)
        let bounds = BlockSelection(.zero, .init(x: 3, y: 3, z: 3))
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.distanceFog = false
        func draw(_ name: String) async throws -> [UInt8] {
            let submission = frame
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
            }
            XCTAssertNil(error, error ?? "")
            var pixels = [UInt8](repeating: 0, count: 512 * 384 * 4)
            texture.getBytes(&pixels, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 384), mipmapLevel: 0)
            if let path = ProcessInfo.processInfo.environment["STRUCTURA_BOUNDARY_CAPTURE"] {
                let folder = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var rgba = pixels
                for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                try ExportImages.png(rgba, width: 512, height: 384).write(to: folder.appendingPathComponent(name + ".png"))
            }
            return pixels
        }
        let baseline = try await draw("empty")
        frame.guides = GuideLines(chunks: false, sections: false, height: 0...15, structureBounds: bounds)
        let current = try await draw("current")
        frame.guides = GuideLines(chunks: false, sections: false, height: 0...15, structureBounds: bounds, expansion: .init(.zero, .init(x: 5, y: 4, z: 5)))
        let expansion = try await draw("expansion")
        XCTAssertNotEqual(current, baseline)
        let boundaryPixels = stride(from: 0, to: current.count, by: 4).filter { index in
            (0..<3).contains { current[index + $0] != baseline[index + $0] }
        }
        XCTAssertGreaterThan(boundaryPixels.filter { min(current[$0], current[$0 + 1], current[$0 + 2]) >= 220 }.count, 30)
        XCTAssertGreaterThan(boundaryPixels.filter { max(current[$0], current[$0 + 1], current[$0 + 2]) <= 120 }.count, 30)
        XCTAssertNotEqual(expansion, current)
        frame.guides = nil
        frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false, brush: false)
        let selected = try await draw("selected")
        XCTAssertNotEqual(current, selected)
        XCTAssertNotEqual(expansion, selected)
        frame.selection = nil
        let cleared = try await draw("cleared")
        XCTAssertEqual(cleared, baseline)
        await renderer.finish()
    }
}
