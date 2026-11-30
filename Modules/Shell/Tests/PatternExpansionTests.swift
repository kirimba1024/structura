import AppKit
import Document
import Editing
import Formats
import Meshing
import RenderStyle
import Rendering
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class PatternExpansionTests: XCTestCase {
    func testRepeatedGrassExpansionAndMoveKeepUniqueSurfacesAndUnchangedNeighbourTerrain() async throws {
        try await checkRepeatedGrassExpansionAndMove()
    }

    private func checkRepeatedGrassExpansionAndMove() async throws {
        let materials = try TestResources.java1211Materials()
        let grass = try BlockCatalog.resolve("grass_block")
        let dirt = try BlockCatalog.resolve("dirt")
        let light = Dictionary(
            uniqueKeysWithValues: (4...6).map { ($0, SavedLightSection(sky: Data(repeating: 255, count: 2048), block: Data(repeating: 0, count: 2048))) })
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -1...1 {
            for x in -1...6 {
                let address = ColumnAddress(x: x, z: z)
                var floor = [UInt16](repeating: 0, count: 4096)
                var surface = floor
                for index in 3840..<4096 { floor[index] = 1 }
                if z == 0, x == 0 || x == 5 { for z in 2...3 { for x in 0..<16 { surface[x + z * 16] = 2 } } }
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [
                        4: SectionPage(y: 4, palette: [.air, dirt, grass], indices: floor),
                        5: SectionPage(y: 5, palette: [.air, dirt, grass], indices: surface),
                    ], sourceBytes: 1, fingerprint: 1, light: light)
            }
        }
        let original = columns
        let healthy = ColumnAddress(x: 5, z: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            original[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let shown = Mutex<PreviewGeometry?>(nil)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                shown.withLock { $0 = geometry }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        let source = BlockSelection(.init(x: 0, y: 80, z: 2), .init(x: 15, y: 80, z: 3))
        let healthyColumn = try XCTUnwrap(original[healthy])
        let initialHealthy = AsyncTestCheckpoint(TerrainMesher.build(healthyColumn, neighbors: original, materials: materials, merge: false))
        func check(_ geometry: PreviewGeometry) {
            var seen = Set<[UInt32]>()
            XCTAssertTrue(geometry.vertices.contains { UInt32($0.texture.w) & RenderPreviewOverlay != 0 })
            for start in stride(from: 0, to: geometry.vertices.count, by: 6) {
                let face = geometry.vertices[start..<start + 6]
                let first = face[face.startIndex]
                let points = Set(
                    (start..<start + 6).map { index in
                        let point = SIMD3<Float>(geometry.position(at: index) - geometry.origin.vector)
                        return [point.x.bitPattern, point.y.bitPattern, point.z.bitPattern]
                    })
                let a = first.position
                let b = geometry.vertices[start + 1].position
                let c = geometry.vertices[start + 2].position
                let normal = simd_cross(SIMD3(b.x - a.x, b.y - a.y, b.z - a.z), SIMD3(c.x - a.x, c.y - a.y, c.z - a.z))
                let facing: [UInt32] = (0..<3).map { normal[$0] < 0 ? 0 : normal[$0] > 0 ? 2 : 1 }
                let key =
                    [first.texture.z.bitPattern, UInt32(first.texture.w) & RenderPreviewOverlay]
                    + facing + points.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 }
                XCTAssertTrue(seen.insert(key).inserted, "Duplicate coplanar grass surface")
            }
        }
        var accepted = 0
        for (distance, cancel) in [(16, false), (32, true), (32, false)] {
            editing.select(source)
            let before = await document.snapshot().stateDigest
            editing.blockTransform.expand(along: .x, by: distance, in: editing)
            editing.blockTransform.finish(in: editing, immediately: false)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            check(try XCTUnwrap(shown.withLock { $0 }, editing.previewFailure ?? "Missing grass expansion preview"))
            let untouched = await document.snapshot().stateDigest
            XCTAssertEqual(untouched, before)
            if cancel {
                editing.cancel()
            } else {
                editing.apply()
                accepted += 1
            }
            await editing.waitForAction()
            await editing.previewWork.wait()
            let history = await document.history()
            XCTAssertEqual(history.cursor, accepted)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.canPaintStructure)
        }
        let point = BlockPosition(x: 4, y: 80, z: 2)
        let target = point + SIMD3(0, 2, 0)
        let beforeMove = await document.snapshot().stateDigest
        for cancel in [true, false] {
            editing.select(BlockSelection(point, point))
            editing.blockTransform.move(target, in: editing)
            editing.blockTransform.finish(in: editing, immediately: false)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            check(try XCTUnwrap(shown.withLock { $0 }, editing.previewFailure ?? "Missing grass move preview"))
            let untouched = await document.snapshot().stateDigest
            XCTAssertEqual(untouched, beforeMove)
            if cancel { editing.cancel() } else { editing.apply() }
            await editing.waitForAction()
            await editing.previewWork.wait()
        }
        let moved = await document.snapshot().stateDigest
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 3)
        let sourceCell = AsyncTestCheckpoint(try await document.readSelection(BlockSelection(point, point)))
        let destination = AsyncTestCheckpoint(try await document.readSelection(BlockSelection(target, target)))
        XCTAssertEqual(sourceCell.value.state(.zero), .air)
        XCTAssertEqual(destination.value.state(.zero), grass)
        editing.undo()
        await editing.waitForAction()
        let undone = await document.snapshot().stateDigest
        XCTAssertEqual(undone, beforeMove)
        editing.redo()
        await editing.waitForAction()
        let redone = await document.snapshot().stateDigest
        XCTAssertEqual(redone, moved)
        let loaded = try await document.column(healthy)
        let intact = try XCTUnwrap(loaded)
        XCTAssertEqual(intact, healthyColumn)
        let finalHealthy = TerrainMesher.build(intact, neighbors: original, materials: materials, merge: false)
        func words(_ quads: [TerrainQuad]) -> [[UInt32]] { quads.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] } }
        XCTAssertEqual(words(finalHealthy.opaque), words(initialHealthy.value.opaque))
        XCTAssertEqual(words(finalHealthy.overlays), words(initialHealthy.value.overlays))
        await editing.finish()
    }

    func testSignedPatternStepsKeepTheOriginalAndTypedBlockData() throws {
        let chest = BlockEntity(
            position: .zero, data: .compound(["id": .string("minecraft:chest"), "Custom": .long(9), "Flag": .byte(1), "Items": .list(type: 10, [])]))
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 3), palette: [.air, BlockState(name: "minecraft:chest", properties: [:])], indices: [1, 0, 0, 0, 0, 0],
            objects: [chest])
        let origin = BlockPosition(x: -17, y: -3, z: -33)
        let selection = clipboard.selection(at: origin)
        let receipt = CapturedSelection(
            revision: 0, value: clipboard, dependencies: .init(columns: [:], extent: nil), request: SelectionRequest(selection: selection))
        let source = PlacementPlan(clipboard: clipboard, origin: origin, source: receipt)
        for axis in BlockAxis.allCases {
            for sign in [-1, 1] {
                let stride = clipboard.size[axis.index]
                let plan = try XCTUnwrap(PatternExpansion.placement(from: source, along: axis, by: sign * stride * 3))
                XCTAssertNil(plan.source)
                XCTAssertEqual(plan.label, "Expand")
                XCTAssertEqual(plan.repeatCount, 3)
                XCTAssertEqual(plan.step[axis.index], sign * stride)
                XCTAssertEqual(plan.clipboard.objects, [chest])
                XCTAssertEqual(plan.clipboard.indices, clipboard.indices)
                let edits = try plan.edits()
                XCTAssertEqual(edits.count, 3)
                for (index, edit) in edits.enumerated() {
                    XCTAssertFalse(edit.removeEntities)
                    XCTAssertFalse(edit.preserveEntityIDs)
                    XCTAssertFalse(edit.selection.lower == selection.lower)
                    XCTAssertEqual(edit.selection.lower, origin + (plan.step &* SIMD3(repeating: index + 1)))
                    XCTAssertEqual(edit.clipboard?.objects.first?.data["Custom"], .long(9))
                }
                if stride > 1 {
                    let partial = try XCTUnwrap(PatternExpansion.placement(from: source, along: axis, by: sign * (stride - 1)))
                    XCTAssertEqual(partial.extent.dimensions[axis.index], stride - 1)
                    XCTAssertEqual(try partial.edits().first?.selection.dimensions[axis.index], stride - 1)
                }
            }
        }
        XCTAssertNil(try PatternExpansion.placement(from: source, along: .x, by: 0))
        XCTAssertEqual(source.source?.selection, selection)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source, along: .x, by: 130))
        XCTAssertThrowsError(try PatternExpansion.placement(from: source, along: .x, by: 513))
    }

    func testSheepExpansionUsesOneBlockStepsInBothVerticalDirections() throws {
        let source = objectPlan([entity("minecraft:sheep", uuid: 9)])
        for sign in [-1, 1] {
            let plan = try XCTUnwrap(PatternExpansion.placement(from: source, along: .y, by: sign * 5))
            XCTAssertEqual(plan.step, SIMD3(0, sign, 0))
            XCTAssertEqual(plan.repeatCount, 5)
            for (index, edit) in try plan.edits().enumerated() {
                let copy = try XCTUnwrap(edit.clipboard?.entities?.first)
                let position = try EntityTree.position(copy) + edit.selection.lower.vector
                let original = try EntityTree.position(XCTUnwrap(source.clipboard.entities?.first)) + source.origin.vector
                XCTAssertEqual(position.y - original.y, Double(sign * (index + 1)), accuracy: 0.00001)
            }
        }
    }

    func testExpansionMeaningDoesNotDependOnItsDisplayedLabel() throws {
        let source = objectPlan([entity("minecraft:sheep", uuid: 9)])
        var plan = try XCTUnwrap(PatternExpansion.placement(from: source, along: .x, by: 3))
        XCTAssertTrue(plan.isExpansion)
        XCTAssertEqual(plan.label, "Expand")
        plan.actionLabel = "Custom title"
        XCTAssertTrue(plan.isExpansion)
        XCTAssertEqual(plan.label, "Custom title")
        let repeated = plan.repeating(2, step: SIMD3(0, 1, 0))
        XCTAssertFalse(repeated.isExpansion)
        XCTAssertNil(repeated.tail)
        XCTAssertEqual(repeated.label, "Paste")
    }

    func testObjectAndEffectLimitsCountPassengersAndRejectPlayers() throws {
        let passenger = entity("minecraft:parrot", uuid: 2)
        guard case .compound(var root) = entity("minecraft:cow", uuid: 1) else { return XCTFail("Expected entity compound") }
        root["Passengers"] = .list(type: 10, [passenger])
        let source = objectPlan([.compound(root)])
        XCTAssertEqual(try PatternExpansion.placement(from: source, along: .x, by: 32)?.repeatCount, 32)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source, along: .x, by: 33))
        let cloud = objectPlan([entity("minecraft:area_effect_cloud", uuid: 3)])
        let stride = 6
        XCTAssertEqual(try PatternExpansion.placement(from: cloud, along: .x, by: stride * 16)?.repeatCount, 16)
        XCTAssertThrowsError(try PatternExpansion.placement(from: cloud, along: .x, by: stride * 17))
        XCTAssertThrowsError(try PatternExpansion.placement(from: objectPlan([entity("minecraft:player", uuid: 4)]), along: .x, by: 1))
    }

    func testPartialLayersKeepTheCorrectEdgeAndTypedContentsWithoutSplittingObjects() throws {
        let near = try SNBT.decode(
            "{id:'minecraft:cow',UUID:[I;1,2,3,4],Pos:[0.25d,0.25d,0.25d],Foreign:99L,Passengers:[{id:'minecraft:parrot',UUID:[I;5,6,7,8],Pos:[0.5d,0.5d,0.5d]}]}"
        )
        let far = try SNBT.decode("{id:'minecraft:sheep',UUID:[I;9,10,11,12],Pos:[2.25d,2.25d,2.25d],Foreign:77L}")
        let chest = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Custom": .long(9), "Items": .list(type: 10, [])]))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 3, 3),
            palette: [BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:chest", properties: [:])],
            indices: [1] + Array(repeating: 0, count: 26), objects: [chest], entities: [near, far])
        for axis in BlockAxis.allCases {
            for sign in [-1, 1] {
                let plan = try XCTUnwrap(PatternExpansion.placement(from: PlacementPlan(clipboard: value, origin: .zero), along: axis, by: sign * 4))
                let edits = try plan.edits()
                XCTAssertEqual(edits.count, 2)
                let tail = try XCTUnwrap(edits.last?.clipboard)
                XCTAssertEqual(tail.size[axis.index], 1)
                XCTAssertEqual(plan.extent.dimensions[axis.index], 4)
                XCTAssertEqual(tail.entities?.count, 1)
                XCTAssertEqual(tail.entities?.first?["Foreign"], .long(sign > 0 ? 99 : 77))
                XCTAssertEqual(tail.entities?.first?["Passengers"]?.items.count ?? 0, sign > 0 ? 1 : 0)
                XCTAssertEqual(tail.objects.count, sign > 0 ? 1 : 0)
                if sign > 0 { XCTAssertEqual(tail.objects.first?.data["Custom"], .long(9)) }
                try tail.validate()
            }
        }
        XCTAssertEqual(value.entities, [near, far])
        XCTAssertEqual(value.objects, [chest])
    }

    func testPartialTransformsKeepTheSameCellsAndTypedObjectsInTheFullTile() throws {
        let value = try partialPattern()
        let definitions = try BlockCatalog.shared.get().blocks
        let allowed = try Dictionary(
            uniqueKeysWithValues: value.palette.map { state in
                let definition = try XCTUnwrap(definitions[state.name])
                return (state.name, definition.properties.mapValues { Set($0) })
            })
        for axis in BlockAxis.allCases {
            for sign in [-1, 1] {
                var plan = try XCTUnwrap(PatternExpansion.placement(from: PlacementPlan(clipboard: value, origin: .zero), along: axis, by: sign * 4))
                for transform in [BlockTransform(axis: axis, mirror: true)] + Array(repeating: BlockTransform(axis: .y, mirror: false), count: 4) {
                    let before = try XCTUnwrap(plan.tail)
                    let size = plan.clipboard.size
                    let changed = try plan.transformed(transform, allowed: allowed)
                    let after = try XCTUnwrap(changed.tail)
                    XCTAssertEqual(changed.step, plan.step)
                    XCTAssertEqual(changed.repeatCount, plan.repeatCount)
                    for y in 0..<before.clipboard.size.y {
                        for z in 0..<before.clipboard.size.z {
                            for x in 0..<before.clipboard.size.x {
                                let point = BlockPosition(x: x, y: y, z: z)
                                let mapped = transform.point(point + before.offset, size: size)
                                let local = BlockPosition(x: mapped.x - after.offset.x, y: mapped.y - after.offset.y, z: mapped.z - after.offset.z)
                                let state = try XCTUnwrap(before.clipboard.state(point))
                                XCTAssertEqual(after.clipboard.state(local), try transform.state(state, allowed: allowed[state.name] ?? [:]))
                            }
                        }
                    }
                    let expected = try before.clipboard.objects.map { object in
                        try transform.blockEntity(
                            object.translated(by: BlockPosition.zero + before.offset, dataVersion: value.dataVersion), size: size,
                            dataVersion: value.dataVersion)
                    }
                    let actual = try after.clipboard.objects.map { try $0.translated(by: BlockPosition.zero + after.offset, dataVersion: value.dataVersion) }
                    XCTAssertEqual(actual, expected)
                    XCTAssertTrue(actual.allSatisfy { $0.data["Custom"]?.tag == 4 && $0.data["Flag"] == .byte(1) })
                    plan = changed
                }
            }
        }
    }

    func testPartialPreviewTransformsThroughCopyControlsAndTheGizmoWithOneUndoRedo() async throws {
        let value = try partialPattern()
        for gizmo in [false, true] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
                DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
            }
            let editing = EditingSession(document: document) { _ in }
            editing.retainClipboard(value)
            editing.setApplyImmediately(false)
            var expected = try XCTUnwrap(PatternExpansion.placement(from: PlacementPlan(clipboard: value, origin: .zero), along: .x, by: -1))
            editing.replacePreview(.placement(expected), accepting: editing.previewDataInput)
            editing.placement.freezePlacement()
            await editing.previewWork.wait()
            let before = await document.snapshot().stateDigest
            let transforms =
                gizmo ? [BlockTransform(axis: .y, mirror: false)] : [BlockTransform(axis: .x, mirror: true), BlockTransform(axis: .y, mirror: false)]
            for transform in transforms {
                expected = try expected.transformed(transform)
                if gizmo {
                    editing.blockTransform.rotate(1, in: editing)
                    editing.blockTransform.finish(in: editing, immediately: false)
                    await editing.blockTransform.waitUntilIdle()
                } else {
                    editing.transformAxis = transform.axis
                    editing.mirrorAxis = transform.axis
                    editing.transform(mirror: transform.mirror)
                    await editing.waitForAction()
                }
                await editing.previewWork.wait()
                let actual = try XCTUnwrap(editing.preview?.placement)
                let tail = try XCTUnwrap(actual.tail)
                let wanted = try XCTUnwrap(expected.tail)
                XCTAssertEqual(actual.origin, expected.origin)
                XCTAssertEqual(tail.offset, wanted.offset)
                XCTAssertEqual(tail.clipboard.size, wanted.clipboard.size)
                XCTAssertEqual(tail.clipboard.indices, wanted.clipboard.indices)
                XCTAssertEqual(tail.clipboard.palette, wanted.clipboard.palette)
                XCTAssertEqual(tail.clipboard.objects, wanted.clipboard.objects)
            }
            let edits = try expected.edits()
            editing.apply()
            await editing.waitForAction()
            let history = await document.history()
            let accepted = await document.snapshot().stateDigest
            XCTAssertEqual(history.entries.count, 1)
            for edit in edits {
                let actual = try await document.readSelection(edit.selection)
                let wanted = try XCTUnwrap(edit.clipboard)
                XCTAssertEqual(actual.indices.map { actual.palette[Int($0)] }, wanted.indices.map { wanted.palette[Int($0)] })
                XCTAssertEqual(actual.objects, wanted.objects)
            }
            editing.undo()
            await editing.waitForAction()
            let undone = await document.snapshot().stateDigest
            XCTAssertEqual(undone, before)
            editing.redo()
            await editing.waitForAction()
            let redone = await document.snapshot().stateDigest
            XCTAssertEqual(redone, accepted)
            await editing.finish()
        }
    }

    func testPasteOptionsPreservePartialContentsUntilTheRepeatLayoutChanges() async throws {
        let value = try partialPattern()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let editing = EditingSession(document: document) { _ in }
        editing.retainClipboard(value)
        editing.setApplyImmediately(false)
        let original = try XCTUnwrap(PatternExpansion.placement(from: PlacementPlan(clipboard: value, origin: .zero), along: .x, by: 4))
        editing.replacePreview(.placement(original), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        try await acceptPasteOptions(
            PasteOptions(includeAir: false, copies: original.repeatCount, step: original.step, filter: "stone"), for: .placement, in: editing)
        let filtered = try XCTUnwrap(editing.preview?.placement)
        XCTAssertNotNil(filtered.tail)
        XCTAssertEqual(filtered.tail?.offset, original.tail?.offset)
        XCTAssertEqual(filtered.extent, original.extent)
        XCTAssertEqual(filtered.label, "Expand")
        for (copies, step) in [(3, original.step), (original.repeatCount, SIMD3(0, 0, 4))] {
            editing.replacePreview(.placement(original), accepting: editing.previewDataInput)
            await editing.previewWork.wait()
            try await acceptPasteOptions(PasteOptions(copies: copies, step: step), for: .placement, in: editing)
            let repeated = try XCTUnwrap(editing.preview?.placement)
            XCTAssertNil(repeated.tail)
            XCTAssertEqual(repeated.label, "Paste")
            let edits = try repeated.edits()
            XCTAssertEqual(edits.count, copies)
            XCTAssertTrue(edits.allSatisfy { $0.clipboard?.size == value.size })
        }
        await editing.finish()
    }

    func testLargePatternsUseTheirWholeSizeAndKeepTheExistingColumnBudget() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1024, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 1024), objects: [])
        let source = PlacementPlan(clipboard: value, origin: .zero)
        let partial = try XCTUnwrap(PatternExpansion.placement(from: source, along: .x, by: 1023))
        XCTAssertEqual(partial.extent.dimensions.x, 1023)
        XCTAssertEqual(try partial.edits().first?.clipboard?.size.x, 1023)
        let one = try XCTUnwrap(PatternExpansion.placement(from: source, along: .x, by: 1024))
        XCTAssertEqual(one.step, SIMD3(1024, 0, 0))
        XCTAssertEqual(one.repeatCount, 1)
        XCTAssertEqual(try PatternExpansion.placement(from: source, along: .x, by: -2048)?.repeatCount, 2)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source, along: .x, by: 3072))
    }

    func testOneBlockDragsOnALargeSelectionAddOnlyTheRequestedLayerWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(64, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = fixture.value.selection(at: .zero)
        let bytes = try Data(contentsOf: fixture.file)
        for axis in BlockAxis.allCases {
            for sign in [-1, 1] {
                editing.select(bounds)
                editing.setApplyImmediately(false)
                let before = await editing.document.snapshot().stateDigest
                editing.blockTransform.expand(along: axis, by: sign, in: editing)
                editing.blockTransform.finish(in: editing, immediately: false)
                await editing.blockTransform.waitUntilIdle()
                await editing.previewWork.wait()
                let plan = try XCTUnwrap(editing.preview?.placement, editing.previewFailure ?? editing.statusModel.message)
                XCTAssertEqual(plan.extent.dimensions[axis.index], 1)
                let layer = try XCTUnwrap(plan.edits().first)
                XCTAssertEqual(layer.selection.dimensions[axis.index], 1)
                XCTAssertEqual(layer.selection.lower[axis], sign > 0 ? fixture.value.size[axis.index] : -1)
                editing.apply()
                await editing.waitForAction()
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.entries.first?.label, "Expand")
                let pasted = try await editing.document.readSelection(layer.selection)
                let source = try XCTUnwrap(layer.clipboard)
                XCTAssertEqual(pasted.indices.map { pasted.palette[Int($0)] }, source.indices.map { source.palette[Int($0)] })
                editing.undo()
                await editing.waitForAction()
                let restored = await editing.document.snapshot().stateDigest
                XCTAssertEqual(restored, before)
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await fixture.session.shutdown()
    }

    func testSingleChestExpandsAlongEverySignedAxisWithOneUndoRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        let bytes = try Data(contentsOf: fixture.file)
        for axis in BlockAxis.allCases {
            for sign in [-1, 1] {
                editing.choose(point, extending: false)
                editing.setApplyImmediately(false)
                let before = await editing.document.snapshot().stateDigest
                editing.blockTransform.expand(along: axis, by: sign * 3, in: editing)
                editing.blockTransform.finish(in: editing, immediately: false)
                await editing.blockTransform.waitUntilIdle()
                await editing.previewWork.wait()
                let plan = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message)
                XCTAssertEqual(plan.repeatCount, 3)
                XCTAssertNil(plan.source)
                XCTAssertNotNil(editing.presentedPreview?.render)
                let untouched = await editing.document.snapshot().stateDigest
                XCTAssertEqual(untouched, before)
                editing.apply()
                await editing.waitForAction()
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.entries.first?.label, "Expand")
                for index in 0...3 {
                    var offset = SIMD3<Int>.zero
                    offset[axis.index] = sign * index
                    let location = point + offset
                    let copied = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(location, location)))
                    XCTAssertEqual(copied.value.palette.compactMap { $0.isAir ? nil : $0.name }, ["minecraft:chest"])
                    XCTAssertEqual(copied.value.objects.first?.data["CustomChest"], .long(99))
                    XCTAssertEqual(copied.value.objects.first?.data["Items"], .list(type: 10, []))
                }
                let accepted = await editing.document.snapshot().stateDigest
                editing.undo()
                await editing.waitForAction()
                let undone = await editing.document.snapshot().stateDigest
                XCTAssertEqual(undone, before)
                editing.redo()
                await editing.waitForAction()
                let redone = await editing.document.snapshot().stateDigest
                XCTAssertEqual(redone, accepted)
                editing.undo()
                await editing.waitForAction()
                XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            }
        }
        await fixture.session.shutdown()
    }

    func testEntityCopiesKeepTypedDataAndUniqueStableUUIDs() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let original = try XCTUnwrap(column?.entities.first)
        editing.select(original)
        editing.blockTransform.expand(along: .x, by: -3, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let addresses = [ColumnAddress(x: -1, z: 0), .init(x: 0, z: 0)]
        var copies: [WorldEntity] = []
        for address in addresses { copies += try await editing.document.column(address)?.entities ?? [] }
        XCTAssertEqual(copies.count, 5)
        XCTAssertEqual(Set(copies.compactMap { EntityIdentity($0.data) }).count, 5)
        XCTAssertTrue(copies.allSatisfy { $0.data["CustomCow"] == .long(42) })
        XCTAssertTrue(copies.contains(original))
        let accepted = await editing.document.snapshot().stateDigest
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.map(\.data), fixture.value.entities)
        editing.redo()
        await editing.waitForAction()
        let redone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(redone, accepted)
        await fixture.session.shutdown()
    }

    func testExpansionCanReturnToZeroAndReverseBeforeItsOnlyCommit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.expand(along: .x, by: 3, in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.repeatCount, 3)
        let prepared = editing.previewHistoryID
        editing.blockTransform.expand(along: .x, by: 3, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertEqual(editing.previewHistoryID, prepared)
        editing.blockTransform.expand(along: .x, by: 0, in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let zero = await editing.document.snapshot().stateDigest
        XCTAssertEqual(zero, before)
        editing.blockTransform.expand(along: .x, by: -3, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.label, "Expand")
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, before)
        await fixture.session.shutdown()
    }

    func testFailedExpansionReleaseRestoresTheCircleBeforeASecondGesture() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        session.input.prefersLook = false
        session.input.active = true
        let point = BlockPosition(x: 5, y: 1, z: 5)
        let selection = BlockSelection(point, point)
        let before = await editing.document.snapshot().stateDigest
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        viewport.layout()
        let camera = CameraSnapshot(
            position: SIMD3(8, 12, -10), forward: simd_normalize(SIMD3<Float>(-2, -10, 16)), aspect: 1.6, inputAt: nil, orthographicSpan: 18)
        let gizmo = viewport.gizmo
        for immediate in [false, true] {
            editing.setApplyImmediately(immediate)
            editing.select(selection)
            viewport.updateGizmo(camera: camera)
            let handle = try XCTUnwrap(gizmo.handles.first { $0.axis == 0 })
            let circle = try XCTUnwrap(handle.expansion)
            let projection = try XCTUnwrap(gizmo.projection)
            let center = try XCTUnwrap(projection.project(point.vector + 0.5))
            let unit = try XCTUnwrap(projection.project(point.vector + 0.5 + SIMD3(1, 0, 0)))
            func dragPoint(_ distance: Double) -> CGPoint {
                CGPoint(x: circle.x + CGFloat(distance) * (unit.x - center.x), y: circle.y + CGFloat(distance) * (unit.y - center.y))
            }
            gizmo.mouseDown(with: try event(.leftMouseDown, circle))
            gizmo.mouseDragged(with: try event(.leftMouseDragged, dragPoint(2)))
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.preview?.placement?.repeatCount, 2)
            gizmo.mouseUp(with: try event(.leftMouseUp, dragPoint(65)))
            await editing.waitForAction()
            await editing.previewWork.wait()
            let reason = try XCTUnwrap(editing.statusModel.actionError)
            XCTAssertTrue(reason.contains("64 copies"), reason)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains(reason) })
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.presentedPreview)
            XCTAssertEqual(editing.selection, selection)
            let refused = await editing.document.snapshot().stateDigest
            XCTAssertEqual(refused, before)
            XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)

            viewport.updateGizmo(camera: camera)
            let retry = try XCTUnwrap(gizmo.handles.first { $0.axis == 0 }?.expansion)
            let sample = dragPoint(2)
            let repeated = dragPoint(2.2)
            let end = dragPoint(3)
            gizmo.mouseDown(with: try event(.leftMouseDown, retry))
            gizmo.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: retry.x + sample.x - circle.x, y: retry.y + sample.y - circle.y)))
            await editing.blockTransform.waitUntilIdle()
            XCTAssertEqual(editing.preview?.placement?.repeatCount, 2)
            let prepared = editing.previewHistoryID
            gizmo.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: retry.x + repeated.x - circle.x, y: retry.y + repeated.y - circle.y)))
            await editing.blockTransform.waitUntilIdle()
            XCTAssertEqual(editing.previewHistoryID, prepared)
            gizmo.mouseUp(with: try event(.leftMouseUp, CGPoint(x: retry.x + end.x - circle.x, y: retry.y + end.y - circle.y)))
            await editing.waitForAction()
            await editing.previewWork.wait()
            if !immediate {
                XCTAssertEqual(editing.preview?.placement?.repeatCount, 3)
                editing.apply()
                await editing.waitForAction()
            }
            XCTAssertEqual(editing.editHistory.currentWorldCursor, 1, editing.statusModel.message)
            let last = point + SIMD3(3, 0, 0)
            let accepted = try await editing.document.readSelection(BlockSelection(last, last))
            XCTAssertEqual(accepted.state(.zero)?.name, "minecraft:chest")
            editing.undo()
            await editing.waitForAction()
            let undone = await editing.document.snapshot().stateDigest
            XCTAssertEqual(undone, before)
        }
        await session.shutdown()
    }

    func testPassengerCopiesKeepForeignTypesAndEnforceTheWholeObjectBudget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        guard case .compound(var root) = entity("minecraft:cow", uuid: 1) else { return XCTFail("Expected entity compound") }
        root["Passengers"] = .list(type: 10, [entity("minecraft:parrot", uuid: 2)])
        root["Foreign"] = .compound(["Byte": .byte(-7), "Longs": .longs([1, UInt64.max]), "Float": .float(0.125)])
        var value = fixture.value
        value.entities = [.compound(root)]
        try StructureFormat.write(value, to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let sourceColumn = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(sourceColumn?.entities.first { $0.id == "minecraft:cow" })
        editing.select(source)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.expand(along: .x, by: 33, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let refused = await editing.document.snapshot().stateDigest
        XCTAssertEqual(refused, before)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("64 new objects"))
        editing.blockTransform.expand(along: .x, by: 2, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let entities = try XCTUnwrap(column?.entities)
        XCTAssertEqual(entities.count, 6)
        XCTAssertEqual(Set(entities.compactMap { EntityIdentity($0.data) }).count, 6)
        let cows = entities.filter { $0.id == "minecraft:cow" }
        XCTAssertEqual(cows.count, 3)
        for cow in cows {
            XCTAssertEqual(cow.data["Foreign"], root["Foreign"])
            XCTAssertEqual(cow.data["Passengers"]?.items.count, 1)
            XCTAssertEqual(cow.data["Passengers"]?.items.first?["Custom"], .long(7))
        }
        XCTAssertTrue(entities.contains(source))
        try await editing.saveAccepted(refreshView: false)
        let reopened = try StructureFormat.read(fixture.file)
        let saved = try WorldEntity.read(.list(type: 10, reopened.entities ?? []), dataVersion: reopened.dataVersion)
        XCTAssertEqual(saved.count, 6)
        XCTAssertEqual(Set(saved.compactMap { EntityIdentity($0.data) }).count, 6)
        for cow in saved where cow.id == "minecraft:cow" { XCTAssertEqual(cow.data["Foreign"], root["Foreign"]) }
        await fixture.session.shutdown()
    }

    func testCirclesStaySeparateFromRotationAcrossCameraOctants() throws {
        let center = SIMD3<Double>(repeating: 0.5)
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 where x != 0 || y != 0 || z != 0 {
                    let toward = simd_normalize(SIMD3<Double>(Double(x) + (x == 0 && z == 0 ? 0.001 : 0), Double(y), Double(z)))
                    for parallel in [false, true] {
                        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
                        let camera = CameraSnapshot(
                            position: center + toward * 30, forward: -SIMD3<Float>(toward), aspect: 4 / 3, inputAt: nil, orthographicSpan: parallel ? 30 : nil)
                        view.update(camera: camera, selection: BlockSelection(.zero, .zero), canExpand: true)
                        XCTAssertFalse(view.handles.isEmpty)
                        for handle in view.handles {
                            let circle = try XCTUnwrap(handle.expansion)
                            XCTAssertEqual(hypot(circle.x - handle.end.x, circle.y - handle.end.y), GizmoMetrics.expansionRadius + 4, accuracy: 0.001)
                            XCTAssertTrue(view.hitTest(circle) === view)
                            XCTAssertFalse(view.rotationControlBounds?.contains(circle) == true)
                            view.mouseMoved(with: try event(.mouseMoved, circle))
                            XCTAssertTrue(
                                view.toolTip?.hasPrefix("Expand along " + ["X", "Y", "Z"][handle.axis]) == true,
                                "\(x),\(y),\(z) parallel=\(parallel) axis=\(handle.axis) point=\(circle) hint=\(view.toolTip ?? "nil")")
                            view.mouseDown(with: try event(.leftMouseDown, circle))
                            XCTAssertTrue(view.isExpanding)
                            view.cancelGesture()
                        }
                    }
                }
            }
        }
    }

    func testViewportCirclesAreVisiblePickableAndSeparateFromMoveArrows() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.setApplyImmediately(true)
        session.input.prefersLook = false
        session.input.active = true
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        viewport.layout()
        let camera = CameraSnapshot(
            position: SIMD3(14, 12, -10), forward: simd_normalize(SIMD3<Float>(-8, -10, 16)), aspect: 1.6, inputAt: nil, orthographicSpan: 18)
        viewport.updateGizmo(camera: camera)
        let view = viewport.gizmo
        XCTAssertEqual(view.handles.compactMap(\.expansion).count, 3)
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 1040 * scale, pixelsHigh: 650 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            for circle in view.handles.compactMap(\.expansion) {
                XCTAssertTrue(view.hitTest(circle) === view)
                XCTAssertFalse(view.rotationControlBounds?.insetBy(dx: -10, dy: -10).contains(circle) == true)
                let color = try XCTUnwrap(bitmap.colorAt(x: Int(circle.x * Double(scale)), y: 650 * scale - Int(circle.y * Double(scale)) - 1))
                XCTAssertGreaterThan(color.alphaComponent, 0.9)
            }
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("expand-xyz-\(scale)x.png"))
            }
        }
        let handle = try XCTUnwrap(view.handles.first { $0.axis == 0 })
        let circle = try XCTUnwrap(handle.expansion)
        let projection = try XCTUnwrap(view.projection)
        let anchor = (try XCTUnwrap(view.bodyBox).lower + point.vector + SIMD3(repeating: 1)) / 2
        let a = try XCTUnwrap(projection.project(anchor))
        let b = try XCTUnwrap(projection.project(anchor + SIMD3(3, 0, 0)))
        let end = CGPoint(x: circle.x + b.x - a.x, y: circle.y + b.y - a.y)
        view.mouseDown(with: try event(.leftMouseDown, circle))
        XCTAssertTrue(view.isExpanding)
        view.mouseUp(with: try event(.leftMouseUp, end))
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let expanded = await editing.document.history()
        XCTAssertEqual(expanded.entries.first?.label, "Expand")
        editing.undo()
        await editing.waitForAction()
        editing.choose(point, extending: false)
        viewport.updateGizmo(camera: camera)
        let arrow = try XCTUnwrap(view.handles.first { $0.axis == 0 })
        let shaft = CGPoint(x: arrow.start.x + (arrow.end.x - arrow.start.x) * 0.75, y: arrow.start.y + (arrow.end.y - arrow.start.y) * 0.75)
        view.mouseDown(with: try event(.leftMouseDown, shaft))
        XCTAssertFalse(view.isExpanding)
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: shaft.x + b.x - a.x, y: shaft.y + b.y - a.y)))
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let moved = await editing.document.history()
        XCTAssertEqual(moved.entries.first?.label, "Move")
        editing.undo()
        await editing.waitForAction()
        let player = try XCTUnwrap(WorldEntity.read(.list(type: 10, [entity("minecraft:player", uuid: 3)])).first)
        editing.select(player)
        viewport.updateGizmo(camera: camera)
        XCTAssertTrue(viewport.gizmo.handles.allSatisfy { $0.expansion == nil })
        await session.shutdown()
    }

    func testCircleCancellationRejectsLateRelease() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(
            position: SIMD3(10, 10, -10), forward: simd_normalize(SIMD3<Float>(-10, -10, 10)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 20)
        view.update(camera: camera, selection: BlockSelection(.zero, .zero), canExpand: true)
        let circle = try XCTUnwrap(view.handles.first?.expansion)
        var finishes = 0
        var expansions = 0
        view.finished = { finishes += 1 }
        view.expand = { _, _ in expansions += 1 }
        view.mouseDown(with: try event(.leftMouseDown, circle))
        XCTAssertTrue(view.isExpanding)
        XCTAssertTrue(view.cancelGesture())
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: circle.x + 90, y: circle.y)))
        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(expansions, 0)
    }

    private func partialPattern() throws -> BlockClipboard {
        let chest = try BlockCatalog.resolve("chest[facing=north]")
        let stone = try BlockCatalog.resolve("stone")
        let gold = try BlockCatalog.resolve("gold_block")
        var indices = [UInt32](repeating: 0, count: 27)
        indices[0] = 1
        indices[26] = 1
        indices[13] = 2
        let objects = [BlockPosition.zero, BlockPosition(x: 2, y: 2, z: 2)].enumerated().map { index, point in
            BlockEntity(
                position: point,
                data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, []), "Custom": .long(Int64(index + 1)), "Flag": .byte(1)]))
        }
        return BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 3), palette: [stone, chest, gold], indices: indices, objects: objects)
    }

    private func objectPlan(_ nodes: [NBT]) -> PlacementPlan {
        PlacementPlan(
            clipboard: BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: nodes,
                entityScope: .entity), origin: .zero, blocks: false)
    }
    private func entity(_ identifier: String, uuid: Int32) -> NBT {
        .compound([
            "id": .string(identifier), "UUID": .ints([1, 2, 3, uuid]), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Custom": .long(7),
        ])
    }
    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
}
