import Batch
import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class BulkNBTWorkflowTests: XCTestCase {
    func testBlockDataNamedPassengersIsOpaqueForEveryAcceptedNBTType() throws {
        for passengers in [BulkNBTFixture.opaquePassengers, .string("vendor"), .compound(["Marker": .int(2)]), .int(42), .list(type: 8, [.string("vendor")])] {
            let value = try BulkNBTFixture.value(passengers: passengers)
            for including in [false, true] {
                let result = try NBTEditing.replacing(value, path: "Marker", literal: "9", includingPassengers: including)
                let original = try XCTUnwrap(value.objects.first)
                let expected = try NBTPath("Marker").replacing(in: original.data, with: .int(9))
                XCTAssertEqual(result.objects.first?.data, expected)
                XCTAssertEqual(result.objects.first?.data["Passengers"], passengers)
                XCTAssertEqual(value.objects.first?.data["Marker"], .int(1))
            }
        }
    }

    func testAnExplicitNestedBlockPathChangesOnlyThatPath() throws {
        let value = try BulkNBTFixture.value()
        for including in [false, true] {
            let result = try NBTEditing.replacing(value, path: "Passengers[0].Marker", literal: "9", includingPassengers: including)
            let original = try XCTUnwrap(value.objects.first?.data)
            let expected = try NBTPath("Passengers[0].Marker").replacing(in: original, with: .int(9))
            XCTAssertEqual(result.objects.first?.data, expected)
            XCTAssertEqual(result.objects.first?.data["Marker"], .int(1))
            XCTAssertEqual(result.objects.first?.data["Passengers"]?.items.first?["Passengers"]?.items.first?["Marker"], .int(3))
        }
    }

    func testANestedBlockMarkerDoesNotTurnAMissingRootPathIntoSuccess() throws {
        let value = try BulkNBTFixture.value(marker: nil)
        XCTAssertThrowsError(try NBTEditing.replacing(value, path: "Marker", literal: "9")) { error in
            XCTAssertTrue(error.localizedDescription.contains("No selected object"), error.localizedDescription)
        }
        XCTAssertEqual(value.objects.first?.data["Passengers"], BulkNBTFixture.opaquePassengers)
    }

    func testMixedBlocksAndEntitiesRecurseOnlyThroughActualEntityPassengers() throws {
        let value = try BulkNBTFixture.value(entities: true)
        for including in [false, true] {
            let result = try NBTEditing.replacing(value, path: "Marker", literal: "9", includingPassengers: including)
            let original = try XCTUnwrap(value.objects.first?.data)
            XCTAssertEqual(result.objects.first?.data, try NBTPath("Marker").replacing(in: original, with: .int(9)))
            XCTAssertEqual(result.objects.first?.data["Passengers"], BulkNBTFixture.opaquePassengers)
            XCTAssertEqual(result.entities, try BulkNBTFixture.changedEntities(value.entities ?? [], passengers: including))
        }
    }

    func testARealPassengerCanBeTheOnlyMatchingEntity() throws {
        var parent = try BulkNBTFixture.fields(BulkNBTFixture.parent)
        parent["Marker"] = nil
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 3, 1), palette: [.air], indices: [BlockClipboard.omitted, BlockClipboard.omitted, BlockClipboard.omitted],
            objects: [], entities: [.compound(parent)], entityScope: .entity)
        let result = try NBTEditing.replacing(value, path: "Marker", literal: "9")
        XCTAssertNil(result.entities?.first?["Marker"])
        XCTAssertEqual(result.entities?.first?["Passengers"]?.items.first?["Marker"], .int(9))
        XCTAssertThrowsError(try NBTEditing.replacing(value, path: "Marker", literal: "9", includingPassengers: false))
    }

    func testOneTypedScalarOrArrayIsAcceptedWithoutTreatingItsCommasAsExtraFields() throws {
        let cases: [(NBT, String, NBT)] = [
            (.byte(1), "9b", .byte(9)), (.short(1), "9s", .short(9)), (.int(1), "9", .int(9)),
            (.long(1), "9007199254740993L", .long(9_007_199_254_740_993)),
            (.float(1), "2.25f", .float(2.25)), (.double(1), "3.5d", .double(3.5)),
            (.string("before"), #""a,b:[]{}""#, .string("a,b:[]{}")),
            (.bytes(Data([0])), "[B;1b,-1b]", .bytes(Data([1, 255]))),
            (.ints([0]), "[I;3,-4]", .ints([3, -4])),
            (.longs([0]), "[L;9007199254740993L,-2L]", .longs([9_007_199_254_740_993, UInt64.max - 1])),
        ]
        for (before, literal, expected) in cases {
            let value = try BulkNBTFixture.value(marker: before)
            let result = try NBTEditing.replacing(value, path: "Marker", literal: literal)
            XCTAssertEqual(result.objects.first?.data["Marker"], expected)
            XCTAssertEqual(result.objects.first?.data["Passengers"], BulkNBTFixture.opaquePassengers)
        }
    }

    func testAnExtraFieldOrRootIsRejectedBeforeAnyValueIsReturned() throws {
        let cases: [(NBT, String)] = [
            (.int(1), "9,Extra:4"), (.int(1), "9,Value:10"), (.int(1), "9} {Other:4"),
            (.ints([0]), "[I;1,2],Extra:4"), (.string("before"), #""value",Extra:4"#),
        ]
        for (before, literal) in cases {
            let value = try BulkNBTFixture.value(marker: before)
            XCTAssertThrowsError(try NBTEditing.replacing(value, path: "Marker", literal: literal))
            XCTAssertEqual(value.objects.first?.data["Marker"], before)
        }
    }

    func testBatchChangesBlockRootsAndRealPassengersAcrossNativeFormats() async throws {
        let folder = try BulkNBTFixture.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "schem", "litematic"] {
            for (index, passengers) in [BulkNBTFixture.opaquePassengers, .string("vendor")].enumerated() {
                let input = folder.appendingPathComponent("source-\(index)." + format)
                let output = folder.appendingPathComponent("changed-\(index)." + format)
                try StructureFormat.write(BulkNBTFixture.value(passengers: passengers, entities: true), to: input)
                let baseline = try StructureFormat.read(input)
                let bytes = try Data(contentsOf: input)
                let text = try await NativeBatch.run(
                    BatchRequest([
                        "set-nbt", "--input", input.path, "--output", output.path, "--nbt-path", "Marker", "--nbt-value", "9",
                    ]))
                let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
                XCTAssertEqual(report["warnings"] as? [String], [])
                let saved = try StructureFormat.read(output)
                let object = try XCTUnwrap(baseline.objects.first)
                XCTAssertEqual(saved.objects.first?.data, try NBTPath("Marker").replacing(in: object.data, with: .int(9)))
                XCTAssertEqual(saved.entities, try BulkNBTFixture.changedEntities(baseline.entities ?? [], passengers: true))
                XCTAssertEqual(saved.size, baseline.size)
                for y in 0..<3 { XCTAssertEqual(saved.state(.init(x: 0, y: y, z: 0)), baseline.state(.init(x: 0, y: y, z: 0))) }
                XCTAssertEqual(try Data(contentsOf: input), bytes)
            }
        }
    }

    func testBatchRejectsMissingRootAndIgnoredExtraLiteralWithoutCreatingOutput() async throws {
        let folder = try BulkNBTFixture.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cases: [(Int, NBT?, String)] = [
            (0, nil, "9"), (1, .int(1), "9,Extra:4"), (2, .ints([0]), "[I;1,2],Extra:4"),
        ]
        for (index, marker, literal) in cases {
            let input = folder.appendingPathComponent("source-\(index).nbt")
            let output = folder.appendingPathComponent("refused-\(index).nbt")
            try StructureFormat.write(BulkNBTFixture.value(marker: marker), to: input)
            let bytes = try Data(contentsOf: input)
            do {
                _ = try await NativeBatch.run(
                    BatchRequest([
                        "set-nbt", "--input", input.path, "--output", output.path, "--nbt-path", "Marker", "--nbt-value", literal,
                    ]))
                XCTFail("A missing target or extra literal field was accepted")
            } catch { XCTAssertTrue(error.localizedDescription.contains(index == 0 ? "No selected object" : "exactly one"), error.localizedDescription) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: input), bytes)
        }
    }

    func testEditorPreviewCancelApplyUndoRedoAndSavePreserveOpaqueBlockData() async throws {
        for passengers in [BulkNBTFixture.opaquePassengers, .string("vendor")] {
            let fixture = try BulkNBTFixture.world(passengers: passengers)
            defer { fixture.base.remove() }
            let document = fixture.base.document()
            let editing = EditingSession(document: document) { _ in }
            editing.setCorner(fixture.object.position, second: false)
            editing.inspectBlock()
            await editing.waitForDataChange()
            editing.objectModel.nbtPath = "Marker"
            editing.objectModel.nbtValue = "9"
            editing.proposeNBTBatch()
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNotNil(editing.preview, editing.previewDetail)
            var column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, fixture.object.data)
            editing.cancel()
            await editing.previewWork.wait()
            XCTAssertNil(editing.preview)
            var history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            editing.objectModel.nbtPath = "Marker"
            editing.objectModel.nbtValue = "9"
            editing.proposeNBTBatch()
            await editing.waitForAction()
            await editing.previewWork.wait()
            editing.apply()
            await editing.waitForAction()
            let expected = try NBTPath("Marker").replacing(in: fixture.object.data, with: .int(9))
            column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, expected)
            history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, fixture.object.data)
            editing.redo()
            await editing.waitForAction()
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let reopened = try XCTUnwrap(AnvilReader(world: fixture.base.world).documentSource(fixture.object.position.column))
                XCTAssertEqual(reopened.column.blockEntities.first?.data, step == 1 ? fixture.object.data : expected)
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
            }
            await editing.finish()
        }
    }

    func testInvalidEditorLiteralKeepsTheDocumentHistoryAndFilesWithoutPreview() async throws {
        for immediate in [false, true] {
            let fixture = try BulkNBTFixture.world(passengers: .string("vendor"))
            defer { fixture.base.remove() }
            let document = fixture.base.document()
            let editing = EditingSession(document: document) { _ in }
            editing.brushModel.applyImmediately = immediate
            editing.setCorner(fixture.object.position, second: false)
            editing.inspectBlock()
            await editing.waitForDataChange()
            let file = fixture.base.world.appendingPathComponent("region/r.0.0.mca")
            let bytes = try Data(contentsOf: file)
            let before = await document.snapshot()
            editing.objectModel.nbtPath = "Marker"
            editing.objectModel.nbtValue = "9,Extra:4"
            editing.proposeNBTBatch()
            await editing.waitForAction()
            let after = await document.snapshot()
            let history = await document.history()
            XCTAssertTrue(editing.statusModel.actionError?.contains("exactly one") == true, editing.statusModel.actionError ?? "Missing error")
            XCTAssertNil(editing.preview)
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertEqual(after.revision, before.revision)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            await editing.finish()
        }
    }

    func testDisplayedPathsChangeOnlyTheChosenBarrelFieldInNativeBatchOutputs() async throws {
        let folder = try BulkNBTFixture.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let template = try BulkNBTFixture.value(passengers: .string("vendor"))
        var fields = try BulkNBTFixture.fields(XCTUnwrap(template.objects.first).data)
        for key in BulkNBTFixture.pathFields.keys { fields[key] = BulkNBTFixture.pathFields[key] }
        let data = NBT.compound(fields)
        let value = BlockClipboard(
            dataVersion: template.dataVersion, size: template.size, palette: template.palette, indices: template.indices,
            objects: [BlockEntity(position: .zero, data: data)])
        let rows = try NBTOutline.rows(data, expanded: [], allExpanded: true)
        for format in ["nbt", "snbt", "schem", "litematic"] {
            let input = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(value, to: input)
            let bytes = try Data(contentsOf: input)
            let source = try XCTUnwrap(StructureFormat.read(input).objects.first?.data)
            for (index, target) in BulkNBTFixture.pathTargets.enumerated() {
                let row = try XCTUnwrap(rows.first { $0.path == target })
                let output = folder.appendingPathComponent("field-\(index)." + format)
                _ = try await NativeBatch.run(
                    BatchRequest([
                        "set-nbt", "--input", input.path, "--output", output.path,
                        "--nbt-path", row.pathText, "--nbt-value", "99",
                    ]))
                let expected = try NBTPath(components: target).replacing(in: source, with: .int(99))
                XCTAssertEqual(try StructureFormat.read(output).objects.first?.data, expected, row.pathText)
                XCTAssertEqual(try Data(contentsOf: input), bytes)
            }
        }
    }

    func testDisplayedLiteralAndNestedPathsStayIndependentThroughEditorHistoryAndSave() async throws {
        for target in BulkNBTFixture.pathTargets.prefix(2) {
            let fixture = try BulkNBTFixture.world(passengers: .string("vendor"), extra: BulkNBTFixture.pathFields)
            defer { fixture.base.remove() }
            let row = try XCTUnwrap(try NBTOutline.rows(fixture.object.data, expanded: [], allExpanded: true).first { $0.path == target })
            let expected = try NBTPath(components: target).replacing(in: fixture.object.data, with: .int(99))
            let document = fixture.base.document()
            let editing = EditingSession(document: document) { _ in }
            editing.setCorner(fixture.object.position, second: false)
            editing.inspectBlock()
            await editing.waitForDataChange()
            editing.objectModel.nbtPath = row.pathText
            editing.objectModel.nbtValue = "99"
            editing.proposeNBTBatch()
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNotNil(editing.preview, editing.previewDetail)
            var column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, fixture.object.data)
            editing.apply()
            await editing.waitForAction()
            column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, expected)
            var history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            column = try await document.column(fixture.object.position.column)
            XCTAssertEqual(column?.blockEntities.first?.data, fixture.object.data)
            editing.redo()
            await editing.waitForAction()
            _ = try await document.save()
            let reopened = try XCTUnwrap(AnvilReader(world: fixture.base.world).documentSource(fixture.object.position.column))
            XCTAssertEqual(reopened.column.blockEntities.first?.data, expected)
            history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            await editing.finish()
        }
    }
}

private enum BulkNBTFixture {
    static let pathFields: NBTCompound = {
        var fields = NBTCompound([
            "a.b": .int(1), "a": .compound(["b": .int(2)]), ".edge.": .int(3), "": .int(4),
            "field[0]": .int(5), "field": .list(type: 3, [.int(6)]), "quote\"\\\n": .int(7),
        ])
        fields["\u{e9}.value"] = .int(8)
        fields["e\u{301}.value"] = .int(9)
        return fields
    }()
    static let pathTargets: [[NBTPath.Component]] = [
        [.key("a.b")], [.key("a"), .key("b")], [.key(".edge.")], [.key("")],
        [.key("field[0]")], [.key("field"), .index(0)], [.key("quote\"\\\n")],
        [.key("\u{e9}.value")], [.key("e\u{301}.value")],
    ]

    static let opaquePassengers: NBT = .list(
        type: 10,
        [
            .compound([
                "Marker": .int(2), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                "Passengers": .list(type: 10, [.compound(["Marker": .int(3), "Foreign": .short(7)])]),
            ])
        ])

    static let parent: NBT = entity(1, marker: 3, y: 0, passengers: [entity(2, marker: 4, y: 1, passengers: [entity(3, marker: 5, y: 2)])])

    static func entity(_ id: Int32, marker: Int32, y: Double, passengers: [NBT] = []) -> NBT {
        .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, id]), "Pos": .list(type: 6, [.double(0.5), .double(y), .double(0.5)]),
            "Marker": .int(marker), "Passengers": .list(type: 10, passengers),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            "mod:cache": .compound(["Marker": .int(7), "Passengers": .string("vendor")]),
        ])
    }

    static func value(passengers: NBT = opaquePassengers, marker: NBT? = .int(1), entities: Bool = false) throws -> BlockClipboard {
        var fields = NBTCompound([
            "id": .string("minecraft:barrel"), "Items": .list(type: 10, []), "Passengers": passengers,
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        fields["Marker"] = marker
        let object = BlockEntity(position: .zero, data: .compound(fields)).moved(to: .zero)
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 3, 1), palette: [try BlockCatalog.resolve("barrel[facing=north,open=false]"), .air], indices: [0, 1, 1],
            objects: [object], entities: entities ? [parent] : nil)
    }

    static func changedEntities(_ roots: [NBT], passengers: Bool) throws -> [NBT] {
        try roots.map { node in
            var result = try NBTPath("Marker").replacing(in: node, with: .int(9))
            if passengers {
                result = try NBTPath("Passengers[0].Marker").replacing(in: result, with: .int(9))
                result = try NBTPath("Passengers[0].Passengers[0].Marker").replacing(in: result, with: .int(9))
            }
            return result
        }
    }

    static func fields(_ value: NBT) throws -> NBTCompound { try SaveWorldFixture.fields(value) }

    static func folder() throws -> URL {
        let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result
    }

    static func world(passengers: NBT, extra: NBTCompound = NBTCompound()) throws -> (base: SaveWorldFixture, object: BlockEntity) {
        let base = try SaveWorldFixture()
        do {
            let point = BlockPosition(x: 2, y: 1, z: 2)
            let value = try value(passengers: passengers)
            let original = try XCTUnwrap(value.objects.first).moved(to: point)
            var objectFields = try fields(original.data)
            for key in extra.keys { objectFields[key] = extra[key] }
            let object = BlockEntity(position: point, data: .compound(objectFields))
            let column = try XCTUnwrap(AnvilReader(world: base.world).read(point.column))
            let page = try XCTUnwrap(column.sections[point.section])
            var indices = Array(page.indices)
            indices[point.index] = UInt16(page.palette.count)
            let replacement = SectionPage(y: point.section, palette: page.palette + [value.palette[0]], indices: indices)
            var root = try fields(base.root())
            var sections = try XCTUnwrap(root["sections"]?.items)
            let index = try XCTUnwrap(sections.firstIndex { $0["Y"]?.integer == point.section })
            var section = try fields(sections[index])
            section["block_states"] = AnvilWriter.blockStates(replacement)
            sections[index] = .compound(section)
            root["sections"] = .list(type: 10, sections)
            root["block_entities"] = .list(type: 10, [object.data])
            root["Heightmaps"] = nil
            try AnvilWriter.write([point.column: NBTWriter.encode(.compound(root))], to: base.world.appendingPathComponent("region"))
            return (base, object)
        } catch {
            base.remove()
            throw error
        }
    }
}
