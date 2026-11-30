import Document
import Editing
import Formats
import Foundation
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class AnonymousEntityMoveTests: XCTestCase {
    func testPlanAndRawMovesInsideAndAcrossChunksPreserveTheTreeThroughSaveAndHistory() async throws {
        for mode in 0..<4 {
            for x in [7.5, 17.5] {
                for raw in [false, true] {
                    let fixture = try Fixture(mode: mode)
                    defer { fixture.remove() }
                    let document = try fixture.document()
                    let original = try await roots(document)
                    let before = try XCTUnwrap(try WorldEntity.read(.list(type: 10, [fixture.cow]), dataVersion: 3955).first)
                    let moved = try EntityTree.translated([before.data], by: SIMD3(x - before.position.x, 0, 0), dataVersion: 3955, scope: .entity)[0]
                    let after = try XCTUnwrap(try WorldEntity.read(.list(type: 10, [moved]), dataVersion: 3955).first)
                    let edits: [RegionEdit]
                    if raw {
                        let point = try EntityTree.block(before.data)
                        let request = SelectionRequest(selection: BlockSelection(point, point), entity: before)
                        let captured = try await document.readSelection(request)
                        let baseline = try SNBT.encode(.compound(["Entities": .list(type: 10, [before.data])]))
                        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, [moved])]))
                        edits = try EntityNBTEdit(original: captured.value, request: request, text: text, baseline: baseline, remove: false).proposal
                            .validatedEdits()
                    } else {
                        edits = try EntityTransformPlan(before: before, after: after, label: "Move cow").edits()
                    }
                    XCTAssertEqual(edits.count, x < 16 ? 1 : 2)
                    let prepared = try await document.prepareEdit(edits, label: "Move cow")
                    XCTAssertTrue(prepared.edit.hasChanges)
                    let previewSource = try await roots(document)
                    XCTAssertEqual(previewSource, original)
                    let applied = try await document.apply(prepared.edit, id: UUID())
                    XCTAssertNotNil(applied)
                    for phase in 0..<3 {
                        if phase == 1 { _ = try await document.undo(id: UUID()) }
                        if phase == 2 { _ = try await document.redo(id: UUID()) }
                        let expected = phase == 1 ? fixture.cow : moved
                        let current = try await roots(document)
                        XCTAssertEqual(current.filter { $0["id"]?.text == "minecraft:cow" }, [expected])
                        XCTAssertEqual(current.filter { $0["id"]?.text == "minecraft:horse" }, [fixture.horse])
                        _ = try await document.save()
                        let disk = try StructureFormat.read(fixture.file)
                        XCTAssertEqual(disk.entities?.filter { $0["id"]?.text == "minecraft:cow" }, [expected])
                        XCTAssertEqual(disk.entities?.filter { $0["id"]?.text == "minecraft:horse" }, [fixture.horse])
                        XCTAssertEqual(disk.state(.zero)?.name, "minecraft:stone")
                        XCTAssertEqual(expected["UUID"], fixture.cow["UUID"])
                        XCTAssertEqual(expected["Passengers"]?.items.first?["UUID"], fixture.cow["Passengers"]?.items.first?["UUID"])
                        XCTAssertEqual(expected["Foreign"], fixture.cow["Foreign"])
                    }
                }
            }
        }
    }

    func testXYZAndNBTEditorPreviewAndImmediateKeepAnonymousSelectionAcrossChunks() async throws {
        for raw in [false, true] {
            for immediate in [false, true] {
                let rotation: NBT? = immediate ? .list(type: 5, [.float(270), .float(10)]) : nil
                let fixture = try Fixture(mode: 0, cowRotation: rotation)
                defer { fixture.remove() }
                let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.directory.appendingPathComponent("logs").path]))
                session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
                await session.waitForOpening()
                let editing = try XCTUnwrap(session.editing, session.details)
                let column = try await editing.document.column(.init(x: 0, z: 0))
                let entity = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:cow" })
                editing.select(entity)
                await editing.waitForSelection()
                editing.setApplyImmediately(immediate)
                let original = try await roots(editing.document)
                if raw {
                    editing.objectModel.nbtPath = "Pos[0]"
                    editing.objectModel.nbtValue = "17.5d"
                    editing.proposeNBTBatch()
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                } else {
                    session.entityTransform.activate(in: session)
                    var pose = EntityPose(entity)
                    pose.position.x = 17.5
                    session.entityTransform.update(pose, in: session)
                    await editing.previewWork.wait()
                }
                if !raw || !immediate {
                    XCTAssertNil(editing.previewFailure, editing.previewDetail)
                    XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                    XCTAssertNotNil(editing.presentedPreview?.edit)
                    XCTAssertNotNil(editing.presentedPreview?.render)
                    let unchanged = try await roots(editing.document)
                    XCTAssertEqual(unchanged, original)
                    if immediate { session.entityTransform.finishGesture(in: session) } else { editing.apply() }
                    await editing.waitForAction()
                }
                XCTAssertEqual(editing.selectedEntity?.position.x, 17.5, editing.statusModel.message)
                let moved = try await roots(editing.document)
                let cow = try XCTUnwrap(moved.first { $0["id"]?.text == "minecraft:cow" })
                XCTAssertNil(cow["UUID"])
                XCTAssertNil(cow["Passengers"]?.items.first?["UUID"])
                XCTAssertEqual(cow["Rotation"], rotation)
                XCTAssertEqual(cow["Foreign"], fixture.cow["Foreign"])
                XCTAssertEqual(moved.filter { $0["id"]?.text == "minecraft:horse" }, [fixture.horse])
                editing.undo()
                await editing.waitForAction()
                let undone = try await roots(editing.document)
                XCTAssertEqual(undone, original)
                editing.redo()
                await editing.waitForAction()
                let redone = try await roots(editing.document)
                XCTAssertEqual(redone, moved)
                _ = try await editing.document.save()
                let disk = try StructureFormat.read(fixture.file)
                XCTAssertEqual(disk.entities?.filter { $0["id"]?.text == "minecraft:cow" }, [cow])
                if !raw {
                    var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
                    pose.yaw = 450
                    XCTAssertTrue(session.entityTransform.update(pose, in: session))
                    await editing.previewWork.wait()
                    editing.apply()
                    await editing.waitForAction()
                    XCTAssertEqual(editing.selectedEntity?.data["Rotation"], .list(type: 5, [.float(90), .float(immediate ? 10 : 0)]))
                    XCTAssertEqual(editing.selectedEntity?.position, pose.position)
                }
                await session.shutdown()
            }
        }
    }

    func testChangedSourceAmbiguityAndPassengerUUIDCollisionKeepTheWholeDocumentAndRedo() async throws {
        for failure in ["changed", "ambiguous", "collision"] {
            let fixture = try Fixture(mode: failure == "collision" ? 2 : 0, failure: failure)
            defer { fixture.remove() }
            let document = try fixture.document()
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
            _ = try await document.undo(id: UUID())
            let history = await document.history()
            let snapshot = await document.snapshot()
            let original = try await roots(document)
            let bytes = try Data(contentsOf: fixture.file)
            let before = try XCTUnwrap(try WorldEntity.read(.list(type: 10, [fixture.cow]), dataVersion: 3955).first)
            let moved = try EntityTree.translated([fixture.cow], by: SIMD3(16, 0, 0), dataVersion: 3955, scope: .entity)
            let after = try XCTUnwrap(try WorldEntity.read(.list(type: 10, moved), dataVersion: 3955).first)
            let edits = try EntityTransformPlan(before: before, after: after, label: "Move cow").edits()
            do {
                _ = try await document.edit(edits, label: "Move cow", id: UUID())
                XCTFail("Applied an ambiguous or stale move")
            } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
            let retained = await document.snapshot()
            let retainedHistory = await document.history()
            let retainedRoots = try await roots(document)
            XCTAssertEqual(retained.stateDigest, snapshot.stateDigest)
            XCTAssertEqual(retainedHistory, history)
            XCTAssertLessThan(retainedHistory.cursor, retainedHistory.entries.count)
            XCTAssertEqual(retainedRoots, original)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        }
    }

    private func roots(_ document: WorldDocument) async throws -> [NBT] {
        var result: [NBT] = []
        for x in 0...1 {
            let column = try await document.column(.init(x: x, z: 0))
            result += try EntityTree.roots(column?.entities ?? [])
        }
        return result
    }

    private struct Fixture {
        let directory: URL
        let file: URL
        let cow: NBT
        let horse: NBT

        init(mode: Int, failure: String? = nil, cowRotation: NBT? = .list(type: 5, [.float(0), .float(0)])) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("anonymous-move-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            file = directory.appendingPathComponent("entities.nbt")
            let passenger = Self.node("pig", x: 1.75, uuid: mode >= 2 ? 2 : nil)
            cow = Self.node("cow", x: 1.5, uuid: mode == 0 ? nil : 1, passengers: [passenger], rotation: cowRotation)
            horse = Self.node(
                "horse", x: 18.5, uuid: mode == 3 ? 3 : nil,
                passengers: mode == 3 || failure == "collision" ? [Self.node("chicken", x: 18.75, uuid: failure == "collision" ? 2 : nil)] : [])
            var roots = [cow, horse]
            if failure == "ambiguous" { roots.append(cow) }
            if failure == "changed" { roots[0] = try NBTPath("Foreign.empty").replacing(in: cow, with: .list(type: 2, [])) }
            let size = SIMD3(32, 3, 2)
            let value = BlockClipboard(
                dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])],
                indices: [1] + Array(repeating: 0, count: size.x * size.y * size.z - 1), objects: [], entities: roots)
            try StructureFormat.write(value, to: file)
        }

        func document() throws -> WorldDocument {
            let source = try StructureSource(file: file)
            let store = WorldStore(world: file, structure: source)
            return WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) { try await store.documentSource($0) }
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }

        private static func node(
            _ id: String, x: Double, uuid: Int32? = nil, passengers: [NBT] = [], rotation: NBT? = .list(type: 5, [.float(0), .float(0)])
        ) -> NBT {
            var fields = NBTCompound([
                "id": .string("minecraft:" + id), "Pos": .list(type: 6, [.double(x), .double(1), .double(0.5)]),
                "Foreign": .compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, []), "name": .string("e\u{301}")]),
            ])
            fields["Rotation"] = rotation
            if let uuid { fields["UUID"] = .ints([0, 0, 0, uuid]) }
            if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
            return .compound(fields)
        }
    }
}
